FactoryBot.define do
  # WorkflowRun
  factory(:workflow_run) do
    title { 'This Workflow Run' }
    with_project_contributor
    workflow { FactoryBot.create(:public_workflow) }

    after(:create) do |workflow_run|
      if workflow_run.content_blob.blank?
        workflow_run.content_blob = FactoryBot.create(:min_content_blob, content_type: 'application/zip',
                                                                         original_filename: 'run.crate.zip',
                                                                         asset: workflow_run)
      else
        workflow_run.content_blob.asset = workflow_run
        workflow_run.content_blob.save
      end
    end
  end

  factory(:public_workflow_run, parent: :workflow_run) do
    policy { FactoryBot.create(:downloadable_public_policy) }
  end

  factory(:private_workflow_run, parent: :workflow_run) do
    policy { FactoryBot.create(:private_policy) }
  end

  factory(:min_workflow_run, class: WorkflowRun) do
    with_project_contributor
    title { 'A Minimal Workflow Run' }
    workflow { FactoryBot.create(:public_workflow) }
    policy { FactoryBot.create(:downloadable_public_policy) }
    after(:create) do |workflow_run|
      workflow_run.content_blob = FactoryBot.create(:min_content_blob, content_type: 'application/zip',
                                                                       original_filename: 'run.crate.zip',
                                                                       asset: workflow_run)
    end
  end

  factory(:max_workflow_run, class: WorkflowRun) do
    with_project_contributor
    title { 'A Maximal Workflow Run' }
    description { 'A run of the workflow on the test data' }
    workflow { FactoryBot.create(:public_workflow) }
    started_at { Time.utc(2026, 12, 1, 10, 0, 0) }
    ended_at { Time.utc(2026, 12, 1, 10, 5, 30) }
    action_status { 'CompletedActionStatus' }
    other_creators { 'Blogs, Joe' }
    assets_creators do
      [AssetsCreator.new(affiliation: 'University of Somewhere',
                         creator: FactoryBot.create(:person, first_name: 'Some', last_name: 'One'))]
    end
    policy { FactoryBot.create(:downloadable_public_policy) }
    after(:create) do |workflow_run|
      workflow_run.content_blob = FactoryBot.create(:min_content_blob, content_type: 'application/zip',
                                                                       original_filename: 'run.crate.zip',
                                                                       asset: workflow_run)
      workflow_run.annotate_with(%w[WorkflowRun-tag1 WorkflowRun-tag2], 'tag', workflow_run.contributor)
      workflow_run.save!
    end
  end
end
