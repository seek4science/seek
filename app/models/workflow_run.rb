# A record of one execution of a Workflow, registered by uploading a Workflow Run RO-Crate.
# A run records something that has happened, so it has no versions and its crate can't be replaced.
class WorkflowRun < ApplicationRecord
  include Seek::Rdf::RdfGeneration

  SCHEMA_ORG = 'https://schema.org/'.freeze

  # The run's action statuses, from Schema.org, with a label and a Bootstrap style for each.
  ACTION_STATUSES = {
    'CompletedActionStatus' => %w[Completed success],
    'FailedActionStatus' => %w[Failed danger],
    'ActiveActionStatus' => %w[Running info],
    'PotentialActionStatus' => %w[Planned default]
  }.freeze

  acts_as_asset

  # The workflow and other details of the run from its crate. Only a public workflow's title is indexed, so that a
  # search can't find runs by the title of a workflow the searcher can't see.
  searchable(auto_index: false) do
    text :workflow_title do
      workflow.title if workflow&.can_view?(nil)
    end
    text :run_details do
      run_search_terms
    end
  end

  has_filter workflow: Seek::Filtering::Filter.new(
    value_field: 'workflow_runs.workflow_id',
    # a workflow the user can't see is labelled as private
    label_mapping: lambda { |ids|
      workflows = Workflow.where(id: ids).index_by(&:id)
      ids.map do |id|
        workflow = workflows[id.to_i]
        workflow&.can_view? ? workflow.title : I18n.t('private_asset')
      end
    }
  )
  has_filter status: Seek::Filtering::Filter.new(
    value_field: 'workflow_runs.action_status',
    label_mapping: ->(statuses) { statuses.map { |status| ACTION_STATUSES[status]&.first || status } }
  )
  has_filter started_at: Seek::Filtering::DateFilter.new(field: :started_at,
                                                         presets: [24.hours, 1.week, 1.month, 1.year, 5.years])

  validates :projects, presence: true, projects: { self: true }
  validates :workflow_version, presence: true, if: :workflow
  validate :workflow_version_exists
  validates :content_blob, presence: true, on: :create
  validate :crate_describes_a_run, on: :create

  # don't add a dependent: :destroy, as the content_blob needs to remain to detect future duplicates
  has_one :content_blob, -> { where(deleted: false) }, as: :asset, foreign_key: :asset_id

  belongs_to :workflow, optional: true

  # the DataFiles the run registered are deleted with it, so they are found before its links to them are
  before_destroy :find_registered_data_files, prepend: true
  after_destroy :destroy_registered_data_files

  # the DataFiles registered for the run's input and output files
  has_many :workflow_run_data_files, dependent: :destroy, inverse_of: :workflow_run
  has_many :data_files, -> { distinct }, through: :workflow_run_data_files
  has_many :input_data_files, -> { where(workflow_run_data_files: { direction: 'input' }).distinct },
           through: :workflow_run_data_files, source: :data_file
  has_many :output_data_files, -> { where(workflow_run_data_files: { direction: 'output' }).distinct },
           through: :workflow_run_data_files, source: :data_file

  has_task :data_file_registration

  # Whether the crate's license, if it has one, is used rather than the one given. The form for registering a run
  # always gives a license, so this is how it says to take it from the crate.
  attribute :use_crate_license, :boolean, default: false

  before_validation :default_workflow_version
  before_validation :fill_in_from_crate, on: :create
  after_create_commit :queue_data_file_registration

  # Workflow runs depend on workflows, so are only available when workflows are too.
  def self.feature_enabled?
    super && Workflow.feature_enabled?
  end

  def self.supports_extended_metadata?
    false
  end

  # A run has no Schema.org description: its RDF comes from its crate.
  def self.rdf_from_ro_crate?
    true
  end

  # The Workflow::Version (or Git::Version) of the workflow that was run.
  def workflow_version_object
    return unless workflow && workflow_version

    workflow.find_version(workflow_version)
  end

  # Reads the run's description from its crate.
  def crate_extractor
    return unless content_blob

    @crate_extractor = nil if @crate_extractor_blob != content_blob
    @crate_extractor_blob = content_blob
    @crate_extractor ||= Seek::WorkflowRunExtractor.new(content_blob)
  end

  # The details of the run shown on its page, read from the crate. A run's crate never changes, so they are cached
  # for as long as it exists.
  def run_details
    return {} unless content_blob

    Rails.cache.fetch("workflow_run_details/v3/#{content_blob.uuid}") do
      extractor = crate_extractor
      next {} unless extractor.valid?

      {
        agent: extractor.agent,
        instrument: extractor.instrument,
        inputs: extractor.inputs,
        outputs: extractor.outputs,
        error_message: extractor.error_message,
        step_count: extractor.step_actions.length,
        conforms_to: extractor.conforms_to
      }
    end
  end

  # The crate's metadata as JSON-LD, for the run's RDF. Its relative ids are made unique to the run by resolving them
  # against <run url>/crate/. It also says that the run is described by the crate, its projects, and which workflow,
  # and version, was run, as the crate itself only refers to its own copy of the workflow. And it says which of the
  # files the crate refers to are registered as DataFiles.
  def ro_crate_metadata
    return unless content_blob

    json = JSON.parse(crate_extractor.metadata_json)
    json['@context'] = [json['@context'], { '@base' => "#{rdf_seek_id}/crate/" }].flatten.compact
    json['@graph'] << rdf_link_entity
    json['@graph'].concat(rdf_data_file_entities)
    JSON.generate(json)
  rescue Seek::WorkflowRunExtractor::Error, JSON::ParserError => e
    Rails.logger.error("Unable to read the RO-Crate of #{self.class.name} #{id} for its RDF: #{e.message}")
    nil
  end

  # The text a run can be found by, from its crate: the agent, the crate's workflow, and the names, parameters, URLs
  # and text values of the inputs and outputs, and any error.
  def run_search_terms
    details = run_details
    return [] if details.blank?

    items = (details[:inputs] + details[:outputs]).flat_map { |item| [item, *all_parts(item)] }
    terms = [details.dig(:agent, :name), details.dig(:instrument, :name), details[:error_message]]
    terms += items.flat_map do |item|
      [item[:name], item[:parameter], item[:url], (item[:value] if item[:value].is_a?(String))]
    end
    terms.compact_blank.uniq
  end

  # The input and output files of the run that have a URL or are in the crate, each with its direction, input or
  # output. The files in a folder are included, with the folder's parameter, but not the folder itself.
  def registrable_files
    details = run_details
    return [] if details.blank?

    files = details[:inputs].map { |item| ['input', item] } + details[:outputs].map { |item| ['output', item] }
    files.flat_map { |direction, item| files_in(item).map { |file| [direction, file] } }
  end

  # Registers each of the run's files as a DataFile, and links it to the run. The DataFile has the run's projects and
  # contributor, and a copy of its sharing policy. A file referenced by URL gives a DataFile that refers to the URL,
  # unless the contributor can see a DataFile that already does, which is linked instead. A file in the crate gives a
  # DataFile with the file's content. A file that can't be registered is logged and left out, so the others still are.
  def register_data_files
    User.with_current_user(contributor&.user) do
      registrable_files.each do |direction, item|
        existing = data_file_for(item)
        data_file = existing || register_data_file(direction, item)
        link = workflow_run_data_files.find_or_initialize_by(data_file: data_file, direction: direction,
                                                             parameter: item[:parameter])
        link.registered ||= existing.nil?
        link.crate_file = item[:crate_file]
        link.save!
      rescue StandardError => e
        Rails.logger.error("Unable to register #{item[:url] || item[:crate_file]} of #{self.class.name} #{id} " \
                           "as a DataFile: #{e.message}")
      end
    end
    # the run's RDF links its DataFiles to the files' URLs
    queue_rdf_generation(true, false)
  end

  # The DataFile for an input or output file: for a file in the crate, the one registered for it, otherwise
  # data_file_for_url.
  def data_file_for(item)
    if item[:crate_file].present?
      workflow_run_data_files.includes(:data_file).detect { |link| link.crate_file == item[:crate_file] }&.data_file
    elsif item[:url].present?
      data_file_for_url(item[:url])
    end
  end

  # The DataFile for a file's URL: one linked to the run, otherwise one the current user can see.
  def data_file_for_url(url)
    linked = workflow_run_data_files.includes(data_file: :content_blob).map(&:data_file)
    linked.detect { |data_file| data_file.content_blob&.url == url } ||
      ContentBlob.where(url: url, asset_type: 'DataFile', deleted: false).filter_map(&:asset).uniq
                 .detect { |data_file| data_file.content_blob&.url == url && data_file.can_view? }
  end

  # How long the run took, in seconds.
  def duration
    ended_at - started_at if started_at && ended_at
  end

  private

  # The run's own statements, with full IRIs so they don't depend on the crate's context: its crate, its projects and
  # the workflow that was run. The workflow is only named if it is public, as with the related items in the
  # Schema.org descriptions.
  def rdf_link_entity
    entity = { '@id' => rdf_seek_id, "#{SCHEMA_ORG}subjectOf" => { '@id' => './' } }
    entity["#{SCHEMA_ORG}producer"] = projects.map { |project| { '@id' => project.rdf_seek_id } } if projects.any?
    if workflow&.can_view?(nil)
      workflow_url = workflow.rdf_seek_id
      entity["#{SCHEMA_ORG}instrument"] = [{ '@id' => workflow_url },
                                           { '@id' => "#{workflow_url}?version=#{workflow_version}" }]
    end
    entity
  end

  # Each public DataFile registered for the run is the same as the file the crate refers to by its URL.
  # Each public DataFile is the same as its file: its URL, or the file's IRI within the crate.
  def rdf_data_file_entities
    workflow_run_data_files.includes(data_file: :content_blob).filter_map do |link|
      data_file = link.data_file
      file = link.crate_file.present? ? "#{rdf_seek_id}/crate/#{link.crate_file}" : data_file&.content_blob&.url
      next unless file.present? && data_file.can_view?(nil)

      { '@id' => data_file.rdf_seek_id, "#{SCHEMA_ORG}sameAs" => { '@id' => file } }
    end.uniq
  end

  # The files with a URL in an input or output: itself if it is a file, otherwise those within it if it is a folder.
  # A file in a folder takes the folder's parameter.
  def files_in(item, parameter = item[:parameter])
    if item[:folder]
      Array.wrap(item[:parts]).flat_map { |part| files_in(part, parameter) }
    elsif item[:url].present? || item[:crate_file].present?
      [item.merge(parameter: parameter)]
    else
      []
    end
  end

  # The files and folders within a folder, at every depth.
  def all_parts(item)
    Array.wrap(item[:parts]).flat_map { |part| [part, *all_parts(part)] }
  end

  def queue_data_file_registration
    WorkflowRunDataFilesJob.perform_later(self) if registrable_files.any?
  end

  def register_data_file(direction, item)
    url = item[:url]
    path = url.present? ? URI.parse(url).path : URI::DEFAULT_PARSER.unescape(item[:crate_file])
    filename = File.basename(path.to_s).presence || item[:name]
    blob = if url.present?
             { url: url }
           else
             { data: crate_extractor.read_crate_file(item[:crate_file]) }
           end
    data_file = DataFile.new(title: item[:name].presence || filename || url,
                             description: data_file_description(direction, item[:parameter]),
                             projects: projects, contributor: contributor, policy: policy.deep_copy)
    DataFile.transaction do
      data_file.save!
      ContentBlob.create!(**blob, original_filename: filename, content_type: item[:encoding_format],
                                  asset: data_file, asset_version: data_file.version)
    end
    data_file.reload
  end

  def find_registered_data_files
    @registered_data_files = workflow_run_data_files.where(registered: true).includes(:data_file)
                                                    .filter_map(&:data_file).uniq
  end

  # Deletes the DataFiles the run registered, unless another run is linked to one, or the user can't delete it, for
  # example because it is now part of an assay. A DataFile that existed already, and was only linked, is kept. With
  # authorization checks disabled, only the DataFile's state is checked.
  def destroy_registered_data_files
    Array.wrap(@registered_data_files).each do |data_file|
      next if data_file.workflow_run_data_files.where.not(workflow_run_id: id).exists?
      next unless authorization_checks_disabled? ? data_file.state_allows_delete? : data_file.can_delete?

      data_file.destroy
    rescue StandardError => e
      Rails.logger.error("Unable to delete DataFile #{data_file.id} of #{self.class.name} #{id}: #{e.message}")
    end
  end

  def data_file_description(direction, parameter)
    for_parameter = ", for its #{parameter} parameter" if parameter.present?
    "#{direction.capitalize} of the #{I18n.t('workflow_run').downcase} \"#{title}\"#{for_parameter}."
  end

  # The workflow that was run is optional. If it is given, the version defaults to its latest.
  def default_workflow_version
    if workflow
      self.workflow_version ||= workflow.latest_version&.version
    else
      self.workflow_version = nil
    end
  end

  # Title, description and license are taken from the crate if left blank, and the license also if use_crate_license
  # is set. The run's times and status always are.
  def fill_in_from_crate
    return unless crate_extractor&.valid?

    attributes = crate_extractor.run_attributes
    %i[title description license].each do |attr|
      self[attr] = attributes[attr] if self[attr].blank?
    end
    self.license = attributes[:license] if use_crate_license && attributes[:license].present?
    %i[started_at ended_at action_status].each do |attr|
      self[attr] = attributes[attr]
    end
  end

  def crate_describes_a_run
    return unless crate_extractor

    crate_extractor.errors.each { |message| errors.add(:content_blob, message) }
  end

  def workflow_version_exists
    return unless workflow && workflow_version
    return if workflow_version_object

    errors.add(:workflow_version, "#{workflow_version} doesn't exist for this #{I18n.t('workflow')}")
  end
end
