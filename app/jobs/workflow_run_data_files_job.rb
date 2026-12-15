# Registers the input and output files of a workflow run as DataFiles, and links them to the run.
class WorkflowRunDataFilesJob < TaskJob
  queue_as QueueNames::DATAFILES

  def perform(workflow_run)
    workflow_run.register_data_files
  end

  def task
    arguments[0].data_file_registration_task
  end
end
