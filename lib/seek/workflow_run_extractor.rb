require 'zip'

module Seek
  # Reads the description of a workflow run from a Workflow Run RO-Crate
  # (https://www.researchobject.org/workflow-run-crate/), or from any RO-Crate describing a run with a CreateAction.
  #
  # Only the crate's metadata file is read from the zip when the crate is described, so that a crate holding large
  # inputs or outputs doesn't have to be unpacked. A file in the crate is read out with read_crate_file when needed.
  class WorkflowRunExtractor
    class Error < StandardError; end

    METADATA_FILENAMES = %w[ro-crate-metadata.json ro-crate-metadata.jsonld].freeze
    MAX_METADATA_SIZE = 20.megabytes
    MAX_FOLDER_DEPTH = 3
    MAX_CRATE_FILE_SIZE = 100.megabytes
    SCHEMA_ORG_PREFIX = %r{\Ahttps?://schema\.org/}

    # source is a ContentBlob, an IO, or the path of the zip file.
    def initialize(source)
      @source = source
    end

    # The crate's metadata file, as it is in the zip.
    def metadata_json
      @metadata_json ||= read_metadata_json
    end

    # A crate is only accepted if it can be read and describes a run.
    def valid?
      errors.empty?
    end

    def errors
      @errors ||= begin
        main_action ? [] : ["The RO-Crate doesn't describe a run: it has no CreateAction."]
      rescue Error => e
        [e.message]
      end
    end

    # The run's name, or else the crate's.
    def title
      action['name'].presence || root['name'].presence
    end

    def description
      root['description'].presence || action['description'].presence
    end

    def license
      Seek::License.normalize(root['license']) if root['license'].present?
    end

    # The content of a file in the crate, given its id, as describe gives it in crate_file.
    def read_crate_file(id)
      metadata_json
      name = zip_path(id)
      raise Error, "The RO-Crate has no file #{id}." unless name && @zip_files.include?(name)

      with_zip do |zip|
        entry = zip.find_entry(name)
        raise Error, "The file #{id} in the RO-Crate is too large." if entry.size > MAX_CRATE_FILE_SIZE

        entry.get_input_stream.read(MAX_CRATE_FILE_SIZE)
      end
    end

    # The ids of the profiles the crate conforms to, such as https://w3id.org/ro/wfrun/workflow/0.5.
    def conforms_to
      (ids(root['conformsTo']) + ids(descriptor&.fetch('conformsTo', nil))).uniq
    end

    def started_at
      parse_time(action['startTime'])
    end

    def ended_at
      parse_time(action['endTime'])
    end

    # The status of the run, without the Schema.org namespace, for example CompletedActionStatus.
    def action_status
      status = action['actionStatus']
      status = status['@id'] if status.is_a?(Hash)
      status&.to_s&.sub(SCHEMA_ORG_PREFIX, '').presence
    end

    def error_message
      action['error'].presence
    end

    # The person or software that ran the workflow, as a Hash of :id, :name and :type.
    def agent
      entity = dereference(Array.wrap(action['agent']).first)
      describe(entity) if entity
    end

    # The workflow that was run, as the crate describes it.
    def instrument
      entity = dereference(Array.wrap(action['instrument']).first)
      describe(entity) if entity
    end

    def inputs
      Array.wrap(action['object']).map { |ref| describe_parameter_value(ref) }.compact
    end

    def outputs
      Array.wrap(action['result']).map { |ref| describe_parameter_value(ref) }.compact
    end

    # The CreateActions for the workflow's steps, described in a Provenance Run Crate.
    def step_actions
      create_actions - [main_action]
    end

    # The attributes of a WorkflowRun that come from the crate.
    def run_attributes
      {
        title: title,
        description: description,
        license: license,
        started_at: started_at,
        ended_at: ended_at,
        action_status: action_status
      }
    end

    # The CreateAction for the run of the workflow as a whole. That is the action whose instrument is the crate's main
    # entity, or the first CreateAction if no action has it.
    def main_action
      @main_action ||= begin
        main_entity_id = Array.wrap(root['mainEntity']).first&.dig('@id')
        create_actions.detect { |action| main_entity_id && ids(action['instrument']).include?(main_entity_id) } ||
          create_actions.first
      end
    end

    private

    def action
      main_action || {}
    end

    def read_metadata_json
      with_zip do |zip|
        entry = metadata_entry(zip)
        raise Error, 'No RO-Crate metadata file was found in the zip.' unless entry
        raise Error, 'The RO-Crate metadata file is too large.' if entry.size > MAX_METADATA_SIZE

        @crate_dir = File.dirname(entry.name)
        @zip_files = zip.entries.select(&:file?).to_set(&:name)

        entry.get_input_stream.read(MAX_METADATA_SIZE).force_encoding('UTF-8')
      end
    end

    # Yields the opened zip, and returns the block's value.
    def with_zip
      result = nil
      open_zip { |zip| result = yield zip }
      result
    rescue Zip::Error
      raise Error, "The file isn't a valid zip file."
    end

    def open_zip(&)
      if @source.is_a?(ContentBlob) && @source.file_exists?
        Zip::File.open(@source.filepath, &)
      elsif @source.is_a?(String) || @source.is_a?(Pathname)
        Zip::File.open(@source.to_s, &)
      else
        io = @source.is_a?(ContentBlob) ? @source.data_io_object : @source
        raise Error, 'The RO-Crate file is missing.' unless io

        io = io.tempfile if io.respond_to?(:tempfile) # an uploaded file

        io.rewind if io.respond_to?(:rewind)
        Zip::File.open_buffer(io, &)
      end
    end

    # The metadata file closest to the top of the zip, as the crate may be within a directory.
    def metadata_entry(zip)
      zip.entries.select { |e| e.file? && METADATA_FILENAMES.include?(File.basename(e.name)) }
         .min_by { |e| e.name.count('/') }
    end

    def graph
      @graph ||= begin
        json = JSON.parse(metadata_json)
        graph = json.is_a?(Hash) && json['@graph']
        raise Error, 'The RO-Crate metadata has no @graph.' unless graph.is_a?(Array)

        graph.select { |entity| entity.is_a?(Hash) && entity['@id'].present? }
      rescue JSON::ParserError
        raise Error, "The RO-Crate metadata isn't valid JSON."
      end
    end

    def entities
      @entities ||= graph.index_by { |entity| entity['@id'] }
    end

    def descriptor
      METADATA_FILENAMES.map { |name| entities[name] }.compact.first
    end

    def root
      @root ||= begin
        root_id = descriptor&.dig('about', '@id') || './'
        entities[root_id] || raise(Error, 'The RO-Crate has no root dataset.')
      end
    end

    def create_actions
      @create_actions ||= graph.select { |entity| types(entity).include?('CreateAction') }
    end

    def dereference(ref)
      id = ref.is_a?(Hash) ? ref['@id'] : nil
      id ? entities[id] || { '@id' => id } : nil
    end

    def describe(entity)
      {
        id: entity['@id'],
        name: entity['name'].presence,
        type: types(entity).join(', ').presence
      }
    end

    def describe_parameter_value(ref)
      entity = dereference(ref)
      return unless entity

      parameter = dereference(Array.wrap(entity['exampleOfWork']).first)
      describe_data(entity).merge(
        parameter: parameter && (parameter['name'].presence || parameter['@id']),
        value: entity['value']
      )
    end

    # A file or folder, with where it can be fetched from, and, for a folder, the files and folders it lists in
    # hasPart. A folder's parts are only listed to a depth of MAX_FOLDER_DEPTH.
    def describe_data(entity, depth = 0)
      folder = folder?(entity)
      description = describe(entity).merge(
        url: folder ? folder_url(entity) : file_url(entity),
        crate_file: (crate_file(entity) unless folder),
        content_size: entity['contentSize'],
        encoding_format: ids(entity['encodingFormat']).first,
        folder: folder
      )
      if folder
        parts = depth < MAX_FOLDER_DEPTH ? Array.wrap(entity['hasPart']).filter_map { |ref| dereference(ref) } : []
        description[:parts] = parts.map { |part| describe_data(part, depth + 1) }
      end
      description
    end

    def folder?(entity)
      types(entity).include?('Dataset')
    end

    # Where a file can be fetched from. The files a run used or made are referenced by URL, rather than included in
    # the crate.
    def file_url(entity)
      return unless types(entity).include?('File')

      http_url(entity)
    end

    # The id of a file that is in the crate's zip, rather than referenced by URL.
    def crate_file(entity)
      id = entity['@id'].to_s
      return unless types(entity).include?('File') && @zip_files&.include?(zip_path(id))

      id
    end

    # Where a file with a relative id is in the zip, or nil for an id that isn't a relative path within the crate.
    def zip_path(id)
      return if id.blank? || id.start_with?('#', '/') || id.match?(/\A[a-z][a-z0-9+.-]*:/i)

      path = Pathname.new(URI::DEFAULT_PARSER.unescape(id)).cleanpath.to_s
      return if path == '.' || path.start_with?('../')

      @crate_dir.nil? || @crate_dir == '.' ? path : File.join(@crate_dir, path)
    end

    # Where a folder is, if it is referenced by URL.
    def folder_url(entity)
      http_url(entity)
    end

    def http_url(entity)
      [entity['@id'], *ids(entity['contentUrl']), *ids(entity['url'])].detect { |url| url.to_s.match?(%r{\Ahttps?://}) }
    end

    def types(entity)
      Array.wrap(entity['@type']).map(&:to_s)
    end

    def ids(value)
      Array.wrap(value).map { |v| v.is_a?(Hash) ? v['@id'] : v }.compact.map(&:to_s)
    end

    def parse_time(value)
      return if value.blank?

      Time.zone.parse(value.to_s)
    rescue ArgumentError
      nil
    end
  end
end
