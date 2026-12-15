class AddRegisteredAndCrateFileToWorkflowRunDataFiles < ActiveRecord::Migration[7.2]
  def change
    add_column :workflow_run_data_files, :registered, :boolean, default: false, null: false
    add_column :workflow_run_data_files, :crate_file, :text
  end
end
