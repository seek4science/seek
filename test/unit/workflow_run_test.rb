require 'test_helper'
require 'minitest/mock'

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

  test "the crate's license can replace the one given" do
    run = FactoryBot.create(:workflow_run, license: 'MIT', use_crate_license: true)
    assert_equal 'CC-BY-4.0', run.license

    # unless the crate has none
    run = FactoryBot.create(:workflow_run, license: 'MIT', use_crate_license: true,
                                           content_blob: FactoryBot.build(:kevins_example_run_crate))
    assert_equal 'MIT', run.license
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
  test 'registering a run queues the registration of its files' do
    assert_enqueued_with(job: WorkflowRunDataFilesJob, queue: QueueNames::DATAFILES) do
      FactoryBot.create(:workflow_run)
    end
  end

  test 'only files with a URL are registered' do
    # its inputs are mostly parameter values, and its outputs have no URL
    run = FactoryBot.create(:workflow_run, content_blob: FactoryBot.build(:kevins_example_run_crate))
    assert_equal [%w[input https://zenodo.org/records/23305303/files/pbmc3k.h5],
                  %w[input https://raw.githubusercontent.com/kevinrue/biofair-nextflow-pipeline/refs/heads/main/data/metadata-filters.json]],
                 run.registrable_files.map { |direction, item| [direction, item[:url]] }

    assert_difference('DataFile.count', 2) do
      run.register_data_files
    end
    assert_equal %w[metadata-filters.json pbmc3k.h5], run.input_data_files.map(&:title).sort
    assert_empty run.output_data_files
    assert_equal "Input of the workflow run \"#{run.title}\".", run.input_data_files.first.description
    assert_nil run.workflow_run_data_files.first.parameter
  end

  test "the files in a folder are registered, with the folder's parameter, but not the folder" do
    run = FactoryBot.create(:workflow_run, content_blob: FactoryBot.build(:nextflow_run_crate))
    outputs = run.registrable_files.select { |direction, _| direction == 'output' }.map(&:last)
    # the MultiQC report, the 6 and 8 files in the two folders, and the execution report
    assert_equal 16, outputs.length
    refute outputs.any? { |item| item[:folder] }
    fastp = outputs.select { |item| item[:crate_file].to_s.start_with?('results/fastp/') }
    assert_equal 6, fastp.length
    assert_equal ['trimmed_reads'], fastp.map { |item| item[:parameter] }.uniq

    run.register_data_files
    data_file = run.output_data_files.detect { |df| df.title == 'sample1.fastp.json' }
    assert data_file
    link = run.workflow_run_data_files.find_by(data_file: data_file)
    assert_equal 'trimmed_reads', link.parameter
    assert_equal 'results/fastp/sample1.fastp.json', link.crate_file
    assert link.registered
    assert_equal 16, run.output_data_files.count

    assert_includes run.run_search_terms, 'sample2_R2_fastqc.html'
    assert_includes run.run_search_terms, 'FastQC reports'
  end

  test 'registers the files as DataFiles' do
    run = FactoryBot.create(:public_workflow_run)
    assert_equal [%w[input https://example.com/data/input.txt], %w[output https://example.com/data/output.txt]],
                 run.registrable_files.map { |direction, item| [direction, item[:url]] }

    assert_difference('DataFile.count', 2) do
      assert_difference('WorkflowRunDataFile.count', 2) do
        run.register_data_files
      end
    end

    input = run.input_data_files.first
    output = run.output_data_files.first
    assert_equal [input, output].sort_by(&:id), run.data_files.sort_by(&:id)
    assert_equal 'input.txt', input.title
    assert_equal "Input of the workflow run \"#{run.title}\", for its input_file parameter.", input.description
    assert_equal 'https://example.com/data/input.txt', input.content_blob.url
    assert_equal 'text/plain', input.content_blob.content_type
    assert_equal 'input.txt', input.content_blob.original_filename
    assert_equal run.projects, input.projects
    assert_equal run.contributor, input.contributor
    assert input.can_view?(nil)
    refute_equal run.policy, input.policy
    assert_equal "Output of the workflow run \"#{run.title}\", for its output_file parameter.", output.description
    assert_equal 'input_file', run.workflow_run_data_files.find_by(data_file: input).parameter
    assert_equal [run], input.workflow_runs.to_a

    # registering again changes nothing
    assert_no_difference(['DataFile.count', 'WorkflowRunDataFile.count']) do
      run.register_data_files
    end
  end

  test 'files in the crate are registered with their content' do
    run = FactoryBot.create(:workflow_run, content_blob: FactoryBot.build(:nextflow_run_crate))
    run.register_data_files

    data_file = run.output_data_files.detect { |df| df.title == 'sample1.fastp.json' }
    blob = data_file.content_blob
    assert_nil blob.url
    assert blob.file_exists?
    assert_equal 'sample1', JSON.parse(File.read(blob.filepath))['sample']
    assert_equal 'sample1.fastp.json', blob.original_filename
    assert_equal 'application/json', blob.content_type
    assert_equal "Output of the workflow run \"#{run.title}\", for its trimmed_reads parameter.", data_file.description

    report = run.output_data_files.detect { |df| df.title == 'Nextflow execution report' }
    assert_equal 'execution_report.html', report.content_blob.original_filename
    assert_equal "Output of the workflow run \"#{run.title}\".", report.description

    # the inputs, the samplesheet and the FASTQ files it lists, referenced by URL, are registered too
    assert_equal 5, run.input_data_files.count
    assert run.input_data_files.all? { |df| df.content_blob.url.present? }

    # registering again changes nothing
    assert_no_difference(['DataFile.count', 'WorkflowRunDataFile.count']) do
      run.register_data_files
    end
  end

  test "registered DataFiles have a copy of the run's sharing policy" do
    person = FactoryBot.create(:person)
    run = FactoryBot.create(:workflow_run,
                            policy: FactoryBot.create(:private_policy,
                                                      permissions: [FactoryBot.build(:edit_permission,
                                                                                     contributor: person)]))
    run.register_data_files

    run.data_files.each do |data_file|
      refute_equal run.policy.id, data_file.policy.id
      assert_equal run.policy.access_type, data_file.policy.access_type
      assert_equal [[person, Policy::EDITING]], data_file.policy.permissions.map { |p| [p.contributor, p.access_type] }
      refute_equal run.policy.permissions.first.id, data_file.policy.permissions.first.id
      assert data_file.can_edit?(person.user)
      refute data_file.can_view?(nil)
    end
  end

  test 'the DataFiles the run registered are deleted with it' do
    run = FactoryBot.create(:workflow_run)
    run.register_data_files
    registered = run.data_files.to_a
    assert_equal 2, registered.length

    # a DataFile that already existed is only linked, so it is kept
    existing = FactoryBot.create(:data_file, contributor: run.contributor, projects: run.projects,
                                             content_blob: FactoryBot.create(:url_content_blob,
                                                                             url: 'https://example.com/elsewhere.txt'))
    run.workflow_run_data_files.create!(data_file: existing, direction: 'input', parameter: 'other')

    # one also used by another run is kept
    other_run = FactoryBot.create(:workflow_run, contributor: run.contributor, projects: run.projects)
    other_run.workflow_run_data_files.create!(data_file: registered.first, direction: 'input', parameter: 'x')

    assert_difference('DataFile.count', -1) do
      disable_authorization_checks { run.destroy }
    end
    refute DataFile.exists?(registered.last.id)
    assert DataFile.exists?(registered.first.id)
    assert DataFile.exists?(existing.id)
  end

  test "registered DataFiles are only deleted with the run if the user can delete them" do
    run = FactoryBot.create(:workflow_run)
    run.register_data_files
    # someone else can manage the run, but not the DataFiles, whose policies were copied before
    other = FactoryBot.create(:person)
    run.policy.permissions.create!(contributor: other, access_type: Policy::MANAGING)

    assert_no_difference('DataFile.count') do
      User.with_current_user(other.user) { run.destroy }
    end
    assert run.destroyed?
  end

  test 'a DataFile the contributor can see with the same URL is linked rather than registered again' do
    run = FactoryBot.create(:workflow_run)
    run.register_data_files
    input = run.input_data_files.first

    other_run = FactoryBot.create(:workflow_run, contributor: run.contributor, projects: run.projects)
    assert_no_difference('DataFile.count') do
      other_run.register_data_files
    end
    assert_equal input, other_run.input_data_files.first
    assert_equal run.output_data_files.to_a, other_run.output_data_files.to_a

    # someone who can't see it gets their own
    someone_else = FactoryBot.create(:workflow_run)
    refute input.can_view?(someone_else.contributor.user)
    assert_difference('DataFile.count', 2) do
      someone_else.register_data_files
    end
    refute_equal input, someone_else.input_data_files.first
  end

  test "a file that can't be registered doesn't stop the others" do
    run = FactoryBot.create(:workflow_run)
    calls = 0
    original = run.method(:register_data_file)
    run.stub(:register_data_file, lambda { |direction, item|
      calls += 1
      raise 'Failed' if direction == 'input'

      original.call(direction, item)
    }) do
      assert_difference('DataFile.count', 1) do
        run.register_data_files
      end
    end
    assert_equal 2, calls
    assert_empty run.input_data_files
    assert_equal 1, run.output_data_files.count
  end

  test 'the job registers the files' do
    run = FactoryBot.create(:workflow_run)
    assert_difference('DataFile.count', 2) do
      WorkflowRunDataFilesJob.perform_now(run)
    end
    assert run.data_file_registration_task.success?
  end
end
