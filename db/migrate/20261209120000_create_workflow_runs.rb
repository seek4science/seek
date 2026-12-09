class CreateWorkflowRuns < ActiveRecord::Migration[7.2]
  def change
    create_table :workflow_runs do |t|
      t.text :title
      t.text :description
      t.bigint :contributor_id
      t.string :first_letter, limit: 1
      t.string :uuid
      t.bigint :policy_id
      t.string :doi
      t.string :license
      t.text :other_creators
      t.string :deleted_contributor
      t.string :external_identifier, limit: 2048
      t.bigint :workflow_id
      t.integer :workflow_version
      t.datetime :started_at
      t.datetime :ended_at
      t.string :action_status
      t.timestamps
      t.index :contributor_id
      t.index :policy_id
      t.index :workflow_id
    end

    create_table :projects_workflow_runs, id: false do |t|
      t.bigint :workflow_run_id
      t.bigint :project_id
      t.index %i[workflow_run_id project_id]
      t.index :project_id
    end

    create_table :workflow_run_auth_lookup do |t|
      t.bigint :user_id
      t.bigint :asset_id
      t.boolean :can_view, default: false
      t.boolean :can_manage, default: false
      t.boolean :can_edit, default: false
      t.boolean :can_download, default: false
      t.boolean :can_delete, default: false
      t.index %i[user_id asset_id can_view], name: 'index_workflow_run_user_id_asset_id_can_view'
      t.index %i[user_id can_view], name: 'index_workflow_run_auth_lookup_on_user_id_and_can_view'
    end
  end
end
