# A record of one execution of a Workflow, registered by uploading a Workflow Run RO-Crate.
# A run records something that has happened, so it has no versions and its crate can't be replaced.
class WorkflowRun < ApplicationRecord
  acts_as_asset

  validates :projects, presence: true, projects: { self: true }
  validates :workflow, presence: true
  validates :workflow_version, presence: true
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

  private

  def default_workflow_version
    self.workflow_version ||= workflow&.latest_version&.version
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
