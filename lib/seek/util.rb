module Seek
  module Util
    # This method removes the special Rails parameters from a params hash provided.
    #
    # NOTE: the provided params collection will not be affected.
    # Instead, a new hash will be returned.
    def self.remove_rails_special_params_from(params, additional_to_remove = [])
      # TODO: Refactor me to use strong param filtering
      params = params.to_unsafe_h if params.is_a?(ActionController::Parameters)
      return {} if params.blank?

      special_params = %w[id format controller action commit].concat(additional_to_remove)
      params.reject { |k, _v| special_params.include?(k.to_s.downcase) }
    end

    def self.clear_cached
      @cache = {}
    end

    def self.ensure_models_loaded
      cache('models_loaded') do
        Dir.glob("#{Rails.root}/app/models/**/*.rb").each do |file|
          unless file.start_with?("#{Rails.root}/app/models/concerns")
            model_name = file.gsub('.rb', '').gsub(File::SEPARATOR, '/').gsub("#{Rails.root}/app/models/", '')
            model_name.camelize.constantize
          end
        end
        true
      end
    end

    def self.persistent_classes
      cache('persistent_classes') do
        ensure_models_loaded
        filter_disabled(ApplicationRecord.descendants)
      end
    end

    # List of activerecord model classes that are directly creatable by a standard user (e.g. uploading a new DataFile, creating a new Assay, but NOT creating a new Project)
    # returns a list of all types that respond_to and return true for user_creatable?
    def self.user_creatable_types
      # FIXME: the user_creatable? is a bit mis-leading since we now support creation of people, projects, programmes by certain people in certain roles.
      cache('creatable_model_classes') do
        persistent_classes.select do |c|
          c.user_creatable?
        end.sort_by { |a| [a.is_asset? ? -1 : 1, a.is_isa? ? -1 : 1, a.name] }
      end
    end

    def self.authorized_types
      cache('policy_authorised_types') do
        persistent_classes.select do |c|
          c.respond_to?(:authorization_supported?) && c.authorization_supported?
        end.sort_by(&:name)
      end
    end

    def self.searchable_types
      # FIXME: hard-coded extra types - are are these items now user_creatable?
      # FIXME: remove the reliance on user-creatable, partly by respond_to?(:reindex) but also take into account if it has been enabled or not
      #- could add a searchable? method
      extras = [Person, Programme, Project, Institution, ISATag, Organism, HumanDisease, ObservationUnit]
      cache('searchable_types') { filter_disabled(user_creatable_types | extras).sort_by(&:name) }
    end

    # The types that generate RDF: those with a Schema.org description, and those described by an RO-Crate, such as
    # WorkflowRun.
    def self.rdf_capable_types
      cache('rdf_capable_types') do
        persistent_classes.select do |c|
          c.include?(Seek::Rdf::RdfGeneration) && (c.schema_org_supported? || c.rdf_from_ro_crate?)
        end.sort_by(&:name)
      end
    end

    def self.schema_org_supported_types
      cache('schema_org_supported_types') do
        persistent_classes.select do |c|
          c.schema_org_supported?
        end
      end.sort_by(&:name)
    end

    def self.asset_types
      cache('asset_types') do
        persistent_classes.select(&:is_asset?).sort_by(&:name)
      end
    end

    def self.inline_viewable_content_types
      # FIXME: needs to be discovered rather than hard-code classes here
      [DataFile, Document, FileTemplate, Model, Presentation, Sop]
    end

    def self.multi_files_asset_types
      asset_types.select do |c|
        c.instance_methods.include?(:content_blobs)
      end
    end

    def self.is_multi_file_asset_type?(klass)
      multi_files_asset_types.any? { |c| c.name == klass.name }
    end

    def self.doiable_asset_types
      cache('doiable_types') do
        persistent_classes.select(&:supports_doi?).sort_by(&:name)
      end
    end

    def self.uuid_types
      cache('uuid_types') do
        persistent_classes.select { |c| c.method_defined?(:uuid) }.sort_by(&:name)
      end
    end

    # determines the batch size for bulk inserts, as sqlite3 below version 3.7.11 doesn't handle it and requires a size
    # of 1
    def self.bulk_insert_batch_size
      cache('bulk_insert_batch_size') do
        default_size = 100
        if database_type == 'sqlite3' && !sqlite3_supports_bulk_inserts
          Rails.logger.info('Sqlite3 version < 3.7.11 detected, so using single rather than bulk inserts')
          1
        else
          default_size
        end
      end
    end

    # whether the sqlite3 version can support bulk inserts, needs to be 3.7.11 or greater
    def self.sqlite3_supports_bulk_inserts
      Gem::Version.new(sqlite3_version) >= Gem::Version.new('3.7.11')
    end

    # the version of the current sqlite3 database
    def self.sqlite3_version
      cache('sqlite3_version') do
        ActiveRecord::Base.connection.select_one('SELECT SQLITE_VERSION()').values[0]
      end
    end

    def self.database_type
      ActiveRecord::Base.connection.instance_values['config'][:adapter]
    end

    # The pid of the running Solid Queue supervisor, if its pidfile (config/initializers/solid_queue.rb)
    # exists and the process is still alive, otherwise nil.
    def self.solid_queue_supervisor_pid
      live_pid_from_pidfile(SolidQueue.supervisor_pidfile)
    end

    # The Solid Queue worker processes with a recent heartbeat. solid_queue_processes is in the
    # application database, so this is readable from the web front end even when the workers run in
    # a different container.
    def self.live_job_workers
      SolidQueue::Process.where(kind: 'Worker')
                         .where('last_heartbeat_at > ?', SolidQueue.process_alive_threshold.ago)
    end

    # The queues this instance is configured to serve, read from config/queue.yml through Solid
    # Queue's own loader so that the feature flag conditions in that file are applied. Unlike
    # active_queue_names this doesn't depend on any workers currently running.
    def self.configured_queue_names
      SolidQueue::Configuration.new.configured_processes
                               .select { |process| process.kind == :worker }
                               .flat_map { |process| process.attributes[:queues].to_s.split(',') }
                               .map(&:strip).reject { |name| name.blank? || name == '*' }.uniq.sort
    end

    # The names of the queues those workers are currently serving.
    def self.active_queue_names
      live_job_workers.flat_map { |process| process.metadata['queues'].to_s.split(',') }
                      .map(&:strip).reject(&:blank?).uniq.sort
    end

    # Read a pid from a pidfile, returning it only if the process is still alive (nil for a missing or
    # stale pidfile). A process owned by another user counts as alive, since it exists.
    def self.live_pid_from_pidfile(path)
      return nil unless path && File.exist?(path)

      pid = File.read(path).strip.to_i
      return nil unless pid.positive?

      Process.kill(0, pid)
      pid
    rescue Errno::ESRCH
      nil # No process with this pid - the pidfile is stale.
    rescue Errno::EPERM
      pid # The process exists but is owned by another user, so we can't signal it. It is still running.
    end

    # Use this to avoid needlessly regenerating the url helper module each time a route needs to be accessed
    def self.routes
      @_routes ||= Rails.application.routes.url_helpers
    end

    def self.python_exec(*args)
      ["python#{python_version}", *args.map(&:to_s)]
    end

    def self.python_version
      @python_version ||= Rails.root.join('.python-version').read.chomp
    end

    def self.lookup_class(class_name, raise: true)
      c = persistent_class_lookup[class_name]
      raise NameError, "#{class_name} not an appropriate class" if c.nil? && raise
      c
    end

    # Would the given archive entry path end up outside the given directory when extracted? (Guards against zip-slip.)
    def self.unsafe_path?(directory, path)
      directory = Pathname(directory)
      dest = directory.join(path)
      dest.expand_path.relative_path_from(directory.expand_path).each_filename.first == '..'
    rescue ArgumentError # Handle unjoinable paths, e.g. on different drives.
      true
    end

    # Safely unzips a given file to the given destination directory.
    # Optionally yields each entry in the zip file to the given block.
    def self.unzip(file, destination, &block)
      directory = Pathname(destination)
      Zip::File.open(file) do |zipfile|
        zipfile.each do |entry|
          next if entry.name_is_directory?
          dest = directory.join(entry.name)
          raise "Unsafe path in zip entry: #{entry.name}" if unsafe_path?(directory, entry.name)

          unless ::File.exist?(dest)
            FileUtils::mkdir_p(::File.dirname(dest))
            entry.extract(entry.name, destination_directory: directory)
          end

          yield entry if block_given?
        end
      end
    end

    private

    def self.persistent_class_lookup
      cache('persistent_class_lookup') do
        lookup = {}
        persistent_classes.each do |klass|
          lookup[klass.name] = klass
        end
        lookup
      end
    end

    def self.cache(name, &block)
      @cache ||= {}
      if Rails.env.development? # Don't use caching in development mode
        block.call
      else
        @cache[name] ||= block.call
      end
    end

    def self.filter_disabled(types)
      types.select(&:feature_enabled?)
    end

    def self.extended_metadata_supported_types
      cache('extended_metadata_supported_types') do
        persistent_classes.select { |c| c.respond_to?(:supports_extended_metadata?) && c.supports_extended_metadata? }.sort_by(&:name)
      end
    end
  end
end
