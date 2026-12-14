require 'test_helper'

class WorkflowRunTest < ActiveSupport::TestCase
  test 'factories' do
    assert FactoryBot.create(:workflow_run).valid?
    assert FactoryBot.create(:min_workflow_run).valid?

    run = FactoryBot.create(:max_workflow_run)
    assert run.valid?
    assert run.content_blob
    assert_equal 'CompletedActionStatus', run.action_status
  end

  test 'run details are taken from the crate' do
    run = FactoryBot.create(:workflow_run, title: nil, description: nil, license: nil)
    assert_equal 'Run of Sort lines', run.title
    assert_equal 'Sorting the lines of a text file in reverse order.', run.description
    assert_equal 'CC-BY-4.0', run.license
    assert_equal Time.utc(2026, 12, 1, 10, 0, 0), run.started_at
    assert_equal Time.utc(2026, 12, 1, 10, 5, 30), run.ended_at
    assert_equal 'CompletedActionStatus', run.action_status
  end

  test 'title, description and license given are kept' do
    run = FactoryBot.create(:workflow_run, title: 'My run', description: 'My description', license: 'MIT')
    assert_equal 'My run', run.title
    assert_equal 'My description', run.description
    assert_equal 'MIT', run.license
    assert_equal 'CompletedActionStatus', run.action_status
  end

  test 'a run of a provenance run crate' do
    run = FactoryBot.create(:workflow_run, title: nil, content_blob: FactoryBot.build(:provenance_run_crate))
    assert_equal 'Run of Sort lines', run.title
    assert_equal 'FailedActionStatus', run.action_status
    assert_nil run.ended_at
  end

  test 'needs a crate that describes a run' do
    run = FactoryBot.build(:workflow_run, content_blob: nil)
    refute run.valid?
    assert run.errors.added?(:content_blob, :blank)

    run = FactoryBot.build(:workflow_run, content_blob: FactoryBot.build(:no_action_run_crate))
    refute run.valid?
    assert_includes run.errors[:content_blob], "The RO-Crate doesn't describe a run: it has no CreateAction."

    run = FactoryBot.build(:workflow_run, content_blob: FactoryBot.build(:not_a_run_crate))
    refute run.valid?
    assert_includes run.errors[:content_blob], 'No RO-Crate metadata file was found in the zip.'
  end

  test 'crate is only checked on create' do
    run = FactoryBot.create(:workflow_run)
    run.title = 'Updated'
    assert run.valid?
    disable_authorization_checks { assert run.save }
    assert_equal 'CompletedActionStatus', run.reload.action_status
  end

  test 'is an asset without versions' do
    run = FactoryBot.create(:workflow_run)
    assert run.is_asset?
    refute run.versioned?
    refute_respond_to run, :versions
  end

  test 'validation' do
    workflow = FactoryBot.create(:public_workflow)
    person = FactoryBot.create(:person)
    run = WorkflowRun.new(title: 'run', workflow: workflow, projects: person.projects, contributor: person,
                          policy: FactoryBot.create(:private_policy),
                          content_blob: FactoryBot.build(:workflow_run_crate))
    assert run.valid?

    # a blank title is taken from the crate
    run.title = nil
    assert run.valid?
    assert_equal 'Run of Sort lines', run.title

    run.projects = []
    refute run.valid?
    run.projects = person.projects

    # the workflow is optional
    run.workflow = nil
    assert run.valid?
  end

  test 'a run without a workflow' do
    run = FactoryBot.create(:workflow_run, workflow: nil, workflow_version: 3)
    assert run.valid?
    assert_nil run.workflow
    assert_nil run.workflow_version
    assert_nil run.workflow_version_object
    assert_equal 'CompletedActionStatus', run.action_status
  end

  test 'workflow version defaults to the latest' do
    workflow = FactoryBot.create(:public_workflow)
    disable_authorization_checks { workflow.save_as_new_version('new version') }
    assert_equal 2, workflow.reload.version

    run = FactoryBot.create(:workflow_run, workflow: workflow)
    assert_equal 2, run.workflow_version
    assert_equal workflow.find_version(2), run.workflow_version_object
  end

  test 'can run an earlier workflow version' do
    workflow = FactoryBot.create(:public_workflow)
    disable_authorization_checks { workflow.save_as_new_version('new version') }

    run = FactoryBot.create(:workflow_run, workflow: workflow, workflow_version: 1)
    assert_equal 1, run.workflow_version
    assert_equal workflow.find_version(1), run.workflow_version_object
  end

  test 'workflow version must exist' do
    run = FactoryBot.build(:workflow_run, workflow_version: 99)
    refute run.valid?
    assert run.errors.key?(:workflow_version)
    assert_nil run.workflow_version_object
  end

  test 'workflow has runs' do
    workflow = FactoryBot.create(:public_workflow)
    run1 = FactoryBot.create(:workflow_run, workflow: workflow)
    run2 = FactoryBot.create(:workflow_run, workflow: workflow)
    FactoryBot.create(:workflow_run)

    assert_equal [run1, run2].sort, workflow.workflow_runs.sort
  end

  test 'workflow with runs cannot be deleted' do
    person = FactoryBot.create(:person)
    workflow = FactoryBot.create(:workflow, contributor: person)
    assert workflow.can_delete?(person.user)

    FactoryBot.create(:workflow_run, workflow: workflow)
    refute workflow.reload.can_delete?(person.user)
  end

  test 'content blob is marked as deleted when the run is destroyed' do
    run = FactoryBot.create(:workflow_run)
    blob = run.content_blob
    refute blob.deleted?

    disable_authorization_checks { run.destroy }
    assert blob.reload.deleted?
  end

  test 'feature enabled' do
    assert WorkflowRun.feature_enabled?

    with_config_value(:workflow_runs_enabled, false) do
      refute WorkflowRun.feature_enabled?
    end

    with_config_value(:workflows_enabled, false) do
      refute WorkflowRun.feature_enabled?
    end
  end
  test 'search terms come from the crate' do
    run = FactoryBot.create(:workflow_run, content_blob: FactoryBot.build(:provenance_run_crate))
    terms = run.run_search_terms

    assert_includes terms, 'Anne Other'
    assert_includes terms, 'Sort lines'
    assert_includes terms, 'Step reverse failed'
    assert_includes terms, 'input.txt'
    assert_includes terms, 'input_file'
    assert_includes terms, 'https://example.com/data/input.txt'
    assert_includes terms, 'reverse'
    assert_equal terms.uniq, terms

    # the failed run has no outputs, but a completed one does
    terms = FactoryBot.create(:workflow_run).run_search_terms
    assert_includes terms, 'output.txt'
    assert_includes terms, 'output_file'
    assert_includes terms, 'https://example.com/data/output.txt'
  end

  test 'no search terms if the crate cannot be read' do
    run = FactoryBot.create(:workflow_run)
    File.delete(run.content_blob.filepath)
    Rails.cache.clear
    run = WorkflowRun.find(run.id)

    assert_empty run.run_search_terms
  end

  test 'filters' do
    assert_includes WorkflowRun.available_filters, :workflow
    assert_includes WorkflowRun.available_filters, :status
    assert_includes WorkflowRun.available_filters, :started_at
  end
end
