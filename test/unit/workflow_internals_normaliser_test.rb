require 'test_helper'

class WorkflowInternalsNormaliserTest < ActiveSupport::TestCase
  OLD_INTERNALS = {
    'inputs' => [{ 'id' => '#main/files', 'type' => [{ 'type' => 'File[]' }], 'description' => %w[Some files] }],
    'outputs' => [{ 'id' => '#main/count', 'type' => [{ 'type' => 'int?' }] }],
    'steps' => [{ 'id' => '#main/step', 'description' => %w[A step] }],
    'links' => []
  }.freeze

  NORMALISED_INTERNALS = {
    'inputs' => [{ 'id' => '#main/files', 'type' => [{ 'type' => 'array', 'items' => [{ 'type' => 'File' }] }],
                   'description' => "Some\nfiles" }],
    'outputs' => [{ 'id' => '#main/count', 'type' => [{ 'type' => 'null' }, { 'type' => 'int' }] }],
    'steps' => [{ 'id' => '#main/step', 'description' => "A\nstep" }],
    'links' => []
  }.freeze

  test 'normalises the internals of workflows, workflow versions and git versions' do
    workflow = FactoryBot.create(:cwl_workflow)
    version = workflow.latest_version
    git_workflow = FactoryBot.create(:local_git_workflow)
    git_version = git_workflow.git_version
    unchanged = FactoryBot.create(:cwl_workflow)
    unchanged.update_column(:metadata, NORMALISED_INTERNALS.to_json)

    workflow.update_column(:metadata, OLD_INTERNALS.to_json)
    version.update_column(:metadata, OLD_INTERNALS.to_json)
    git_workflow.update_column(:metadata, OLD_INTERNALS.to_json)
    git_version.update_column(:resource_attributes,
                              git_version.resource_attributes.merge('metadata' => OLD_INTERNALS.to_json))

    assert_equal 4, Seek::WorkflowInternalsNormaliser.run

    assert_equal NORMALISED_INTERNALS, JSON.parse(workflow.reload.metadata)
    assert_equal NORMALISED_INTERNALS, JSON.parse(version.reload.metadata)
    assert_equal NORMALISED_INTERNALS, JSON.parse(git_workflow.reload.metadata)
    assert_equal NORMALISED_INTERNALS, JSON.parse(git_version.reload.resource_attributes['metadata'])
    assert_equal NORMALISED_INTERNALS, JSON.parse(unchanged.reload.metadata)

    assert_equal 0, Seek::WorkflowInternalsNormaliser.run
  end

  test 'skips metadata that is not valid JSON' do
    workflow = FactoryBot.create(:cwl_workflow)
    workflow.update_column(:metadata, 'not json')
    workflow.latest_version.update_column(:metadata, nil)

    assert_nothing_raised { Seek::WorkflowInternalsNormaliser.run }
    assert_equal 'not json', workflow.reload.metadata
  end
end
