# A record of one execution of a Workflow, registered by uploading a Workflow Run RO-Crate.
# A run records something that has happened, so it has no versions and its crate can't be replaced.
class WorkflowRun < ApplicationRecord
  acts_as_asset

  validates :projects, presence: true, projects: { self: true }
  validates :workflow, presence: true
  validates :workflow_version, presence: true
  validate :workflow_version_exists

  # don't add a dependent: :destroy, as the content_blob needs to remain to detect future duplicates
  has_one :content_blob, -> { where(deleted: false) }, as: :asset, foreign_key: :asset_id

  belongs_to :workflow, optional: true

  before_validation :default_workflow_version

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

  private

  def default_workflow_version
    self.workflow_version ||= workflow&.latest_version&.version
  end

  def workflow_version_exists
    return unless workflow && workflow_version
    return if workflow_version_object

    errors.add(:workflow_version, "#{workflow_version} doesn't exist for this #{I18n.t('workflow')}")
  end
end
