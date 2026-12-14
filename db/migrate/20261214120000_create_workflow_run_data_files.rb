class CreateWorkflowRunDataFiles < ActiveRecord::Migration[7.2]
  def change
    create_table :workflow_run_data_files do |t|
      t.bigint :workflow_run_id
      t.bigint :data_file_id
      t.string :direction
      t.string :parameter
      t.timestamps
    end

    add_index :workflow_run_data_files, %i[workflow_run_id data_file_id], name: 'index_workflow_run_data_files_on_run'
    add_index :workflow_run_data_files, %i[data_file_id workflow_run_id],
              name: 'index_workflow_run_data_files_on_data_file'
  end
end
