FactoryBot.define do
  # Workflow Run RO-Crates
  factory(:workflow_run_crate, parent: :content_blob) do
    original_filename { 'workflow-run.crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/workflow-run.crate.zip')) }
  end

  factory(:provenance_run_crate, parent: :content_blob) do
    original_filename { 'provenance-run.crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/provenance-run.crate.zip')) }
  end

  # a run of the example Nextflow pipeline, two of whose outputs are folders listing their files
  factory(:nextflow_run_crate, parent: :content_blob) do
    original_filename { 'nextflow-run.crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/nextflow-run.crate.zip')) }
  end

  # a run of a Nextflow pipeline, whose inputs are mostly parameter values and whose outputs have no URL
  factory(:kevins_example_run_crate, parent: :content_blob) do
    original_filename { 'kevins-example.crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/kevins-example.crate.zip')) }
  end

  factory(:no_action_run_crate, parent: :content_blob) do
    original_filename { 'no-action.crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/no-action.crate.zip')) }
  end

  factory(:not_a_run_crate, parent: :content_blob) do
    original_filename { 'not-a-crate.zip' }
    content_type { 'application/zip' }
    data { File.binread(Rails.root.join('test/fixtures/files/workflow_runs/not-a-crate.zip')) }
  end

  # WorkflowRun
  factory(:workflow_run) do
    title { 'This Workflow Run' }
    with_project_contributor
    workflow { FactoryBot.create(:public_workflow) }
    content_blob { FactoryBot.build(:workflow_run_crate) }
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
    content_blob { FactoryBot.build(:workflow_run_crate) }
  end

  factory(:max_workflow_run, class: WorkflowRun) do
    with_project_contributor
    title { 'A Maximal Workflow Run' }
    description { 'A run of the workflow on the test data' }
    workflow { FactoryBot.create(:public_workflow) }
    other_creators { 'Blogs, Joe' }
    assets_creators do
      [AssetsCreator.new(affiliation: 'University of Somewhere',
                         creator: FactoryBot.create(:person, first_name: 'Some', last_name: 'One'))]
    end
    policy { FactoryBot.create(:downloadable_public_policy) }
    content_blob { FactoryBot.build(:workflow_run_crate) }
    after(:create) do |workflow_run|
      workflow_run.annotate_with(%w[WorkflowRun-tag1 WorkflowRun-tag2], 'tag', workflow_run.contributor)
      workflow_run.save!
    end
  end
end
