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

  before_validation :default_workflow_version
  before_validation :fill_in_from_crate, on: :create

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

    Rails.cache.fetch("workflow_run_details/#{content_blob.uuid}") do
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
  # against <run url>/crate/. It also says that the run is described by the crate, and which workflow, and version,
  # was run, as the crate itself only refers to its own copy of the workflow.
  def ro_crate_metadata
    return unless content_blob

    json = JSON.parse(crate_extractor.metadata_json)
    json['@context'] = [json['@context'], { '@base' => "#{rdf_seek_id}/crate/" }].flatten.compact
    json['@graph'] << rdf_link_entity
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

    items = details[:inputs] + details[:outputs]
    terms = [details.dig(:agent, :name), details.dig(:instrument, :name), details[:error_message]]
    terms += items.flat_map do |item|
      [item[:name], item[:parameter], item[:url], (item[:value] if item[:value].is_a?(String))]
    end
    terms.compact_blank.uniq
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

  # The workflow that was run is optional. If it is given, the version defaults to its latest.
  def default_workflow_version
    if workflow
      self.workflow_version ||= workflow.latest_version&.version
    else
      self.workflow_version = nil
    end
  end

  # Title, description and license are taken from the crate if left blank. The run's times and status always are.
  def fill_in_from_crate
    return unless crate_extractor&.valid?

    attributes = crate_extractor.run_attributes
    %i[title description license].each do |attr|
      self[attr] = attributes[attr] if self[attr].blank?
    end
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
