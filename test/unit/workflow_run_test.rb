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
                          policy: FactoryBot.create(:private_policy))
    assert run.valid?

    run.title = nil
    refute run.valid?
    assert run.errors.added?(:title, :blank)
    run.title = 'run'

    run.projects = []
    refute run.valid?
    run.projects = person.projects

    run.workflow = nil
    refute run.valid?
    assert run.errors.added?(:workflow, :blank)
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
end
