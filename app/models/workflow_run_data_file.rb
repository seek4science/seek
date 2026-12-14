# Links a workflow run to a DataFile registered for one of its input or output files.
class WorkflowRunDataFile < ApplicationRecord
  DIRECTIONS = %w[input output].freeze

  belongs_to :workflow_run, inverse_of: :workflow_run_data_files
  belongs_to :data_file, inverse_of: :workflow_run_data_files

  validates :direction, inclusion: { in: DIRECTIONS }
end
