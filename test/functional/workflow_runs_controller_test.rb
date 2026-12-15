require 'test_helper'

class WorkflowRunsControllerTest < ActionController::TestCase
  include AuthenticatedTestHelper
  include SharingFormTestHelper
  include GeneralAuthorizationTestCases

  def setup
    @person = FactoryBot.create(:person)
    @workflow = FactoryBot.create(:public_workflow, contributor: @person)
  end

  test 'index' do
    public_run = FactoryBot.create(:public_workflow_run)
    private_run = FactoryBot.create(:private_workflow_run)

    get :index, params: { page: 'all' }

    assert_response :success
    assert_includes assigns(:workflow_runs), public_run
    assert_not_includes assigns(:workflow_runs), private_run
  end

  test 'filter by workflow and status' do
    failed_crate = FactoryBot.build(:provenance_run_crate)
    run = FactoryBot.create(:public_workflow_run, workflow: @workflow)
    failed_run = FactoryBot.create(:public_workflow_run, workflow: @workflow, content_blob: failed_crate)
    other_run = FactoryBot.create(:public_workflow_run)

    get :index, params: { filter: { workflow: @workflow.id } }
    assert_response :success
    assert_equal [failed_run, run].sort_by(&:id), assigns(:workflow_runs).sort_by(&:id)

    get :index, params: { filter: { workflow: @workflow.id, status: 'FailedActionStatus' } }
    assert_response :success
    assert_equal [failed_run], assigns(:workflow_runs).to_a

    get :index, params: { page: 'all' }
    assert_response :success
    assert_select '.filter-category[data-filter-category=?]', 'status' do
      assert_select '.filter-option[title=?]', 'Completed'
      assert_select '.filter-option[title=?]', 'Failed'
    end
    assert_select '.filter-category[data-filter-category=?]', 'workflow' do
      assert_select '.filter-option[title=?]', @workflow.title
      assert_select '.filter-option[title=?]', other_run.workflow.title
    end
  end

  test "a workflow the user can't see is labelled as hidden in the filter" do
    private_workflow = FactoryBot.create(:workflow, policy: FactoryBot.create(:private_policy))
    FactoryBot.create(:public_workflow_run, workflow: private_workflow)

    get :index, params: { page: 'all' }

    assert_response :success
    assert_select '.filter-category[data-filter-category=?]', 'workflow' do
      assert_select '.filter-option[title=?]', I18n.t('private_asset')
      assert_select '.filter-option[title=?]', private_workflow.title, count: 0
    end
  end

  test 'index of the runs of a workflow' do
    run = FactoryBot.create(:public_workflow_run, workflow: @workflow)
    other_run = FactoryBot.create(:public_workflow_run)

    get :index, params: { workflow_id: @workflow.id, page: 'all' }

    assert_response :success
    assert_includes assigns(:workflow_runs), run
    assert_not_includes assigns(:workflow_runs), other_run
  end

  test 'show' do
    run = FactoryBot.create(:public_workflow_run, workflow: @workflow)

    get :show, params: { id: run }

    assert_response :success
    assert_select 'h1', text: /This Workflow Run/
    assert_select 'dd a[href=?]', workflow_path(@workflow, version: 1), text: 'This Workflow (version 1)'
    assert_select '#workflow-run-status .label-success', text: 'Completed'
    assert_select '#workflow-run-agent a[href=?]', 'https://orcid.org/0000-0002-1825-0097', text: 'Josiah Carberry'
    assert_select 'dd', text: '5 minutes and 30 seconds'
    assert_select 'dd', text: 'Process Run Crate 0.5, Workflow Run Crate 0.5'

    assert_select '#workflow-run-inputs tbody tr', count: 2
    assert_select '#workflow-run-inputs tbody tr:nth-child(1) td:nth-child(4)', text: '12 Bytes'
    assert_select '#workflow-run-inputs a[href=?]', 'https://example.com/data/input.txt', text: 'input.txt'
    assert_select '#workflow-run-inputs code', text: 'true'
    assert_select '#workflow-run-outputs tbody tr', count: 1
    assert_select '#workflow-run-outputs a[href=?]', 'https://example.com/data/output.txt', text: 'output.txt'
  end

  test 'show links the files to their DataFiles' do
    run = FactoryBot.create(:public_workflow_run, workflow: @workflow)

    # registering the files is queued when the run is created
    assert run.data_file_registration_task.in_progress?
    get :show, params: { id: run }
    assert_response :success
    assert_select '#workflow-run-inputs tbody tr:nth-child(1) td:last-child', text: 'Being registered'
    # a parameter value has no file to register
    assert_select '#workflow-run-inputs tbody tr:nth-child(2) td:last-child', text: ''

    run.data_file_registration_task.update!(status: Task::STATUS_FAILED)
    get :show, params: { id: run }
    assert_select '#workflow-run-inputs tbody tr:nth-child(1) td:last-child', text: 'Not registered'

    run.register_data_files
    input = run.input_data_files.first
    output = run.output_data_files.first
    get :show, params: { id: run }
    assert_response :success
    assert_select '#workflow-run-inputs td:last-child a[href=?]', data_file_path(input), text: 'input.txt'
    assert_select '#workflow-run-outputs td:last-child a[href=?]', data_file_path(output), text: 'output.txt'

    # a DataFile the user can't see is hidden
    disable_authorization_checks { output.update!(policy: FactoryBot.create(:private_policy)) }
    get :show, params: { id: run }
    assert_select '#workflow-run-outputs td:last-child .none_text', text: I18n.t('private_asset')
    assert_select '#workflow-run-outputs td:last-child a', count: 0
  end

  test 'the DataFiles of a run, and the runs of a DataFile' do
    run = FactoryBot.create(:public_workflow_run)
    run.register_data_files
    data_file = run.input_data_files.first

    get :index, params: { data_file_id: data_file.id }
    assert_response :success
    assert_equal [run], assigns(:workflow_runs).to_a

    assert_equal :data_files, WorkflowRun.related_type_methods['DataFile']
    assert_equal :workflow_runs, DataFile.related_type_methods['WorkflowRun']
    assert_equal run.data_files.sort_by(&:id), run.get_related('DataFile').sort_by(&:id)
    assert_equal [run], data_file.get_related('WorkflowRun')
  end

  test 'show lists the files in a folder below it' do
    run = FactoryBot.create(:public_workflow_run, content_blob: FactoryBot.build(:nextflow_run_crate))

    get :show, params: { id: run }

    assert_response :success
    assert_select '#workflow-run-outputs tbody' do
      # the report, then each folder followed by its files, then the execution report in the crate
      assert_select 'tr.workflow-run-item', count: 4
      assert_select 'tr.workflow-run-folder-part', count: 14
      assert_select 'tr.workflow-run-item:nth-child(2) td:nth-child(1)', text: 'trimmed_reads'
      assert_select 'tr.workflow-run-item:nth-child(2) .glyphicon-folder-open'
      assert_select 'tr.workflow-run-item:nth-child(2) td:nth-child(2)', text: 'Trimmed reads'
      # the folder in the crate has no URL, and isn't itself registered
      assert_select 'tr.workflow-run-item:nth-child(2) a', count: 0
      assert_select 'tr.workflow-run-item:nth-child(2) td:last-child', text: ''
      assert_select 'tr:nth-child(3).workflow-run-folder-part td:nth-child(2)', text: 'sample1_1.trimmed.fastq'
      assert_select 'tr:nth-child(3).workflow-run-folder-part td:nth-child(1)', text: ''
      assert_select 'tr:nth-child(3).workflow-run-folder-part td:nth-child(4)', text: '219 Bytes'
      assert_select 'tr:nth-child(3).workflow-run-folder-part td:last-child', text: 'Being registered'
      # a file in the crate that isn't in a folder
      assert_select 'tr.workflow-run-item:last-child td:nth-child(2)', text: 'Nextflow execution report'
      assert_select 'tr.workflow-run-item:last-child td:last-child', text: 'Being registered'
    end
  end

  test 'show links the files in the crate to their DataFiles once registered' do
    run = FactoryBot.create(:public_workflow_run, content_blob: FactoryBot.build(:nextflow_run_crate))
    run.register_data_files
    data_file = run.output_data_files.detect { |df| df.title == 'sample1.fastp.json' }

    get :show, params: { id: run }

    assert_response :success
    assert_select '#workflow-run-outputs tbody' do
      assert_select 'a[href=?]', data_file_path(data_file), text: 'sample1.fastp.json'
    end
  end

  test 'show a failed run' do
    run = FactoryBot.create(:public_workflow_run, content_blob: FactoryBot.build(:provenance_run_crate))

    get :show, params: { id: run }

    assert_response :success
    assert_select '#workflow-run-status .label-danger', text: 'Failed'
    assert_select 'dd', text: 'Step reverse failed'
    assert_select 'dd', text: /Provenance Run Crate 0.5/
    assert_select '#workflow-run-outputs .none_text', text: 'None'
  end

  test "show doesn't link to a workflow that can't be seen" do
    workflow = FactoryBot.create(:workflow, policy: FactoryBot.create(:private_policy))
    run = FactoryBot.create(:public_workflow_run, workflow: workflow)

    get :show, params: { id: run }

    assert_response :success
    assert_select 'dd a[href=?]', workflow_path(workflow, version: 1), count: 0
  end

  test 'show rdf' do
    run = FactoryBot.create(:public_workflow_run, workflow: @workflow)

    get :show, params: { id: run, format: :rdf }

    assert_response :success
    graph = RDF::Graph.new { |g| RDF::Reader.for(:ttl).new(@response.body) { |r| g << r } }
    assert graph.has_statement?(RDF::Statement(run.rdf_resource, RDF::URI('https://schema.org/instrument'),
                                               @workflow.rdf_resource))
  end

  test 'download the crate' do
    run = FactoryBot.create(:public_workflow_run)

    get :download, params: { id: run }

    assert_response :success
    assert_equal 'application/zip', @response.header['Content-Type']
    assert_equal File.binread(Rails.root.join('test/fixtures/files/workflow_runs/workflow-run.crate.zip')),
                 @response.body
  end

  test 'new' do
    login_as(@person)

    get :new

    assert_response :success
    assert_select 'select#workflow_run_workflow_id option[value=?]', @workflow.id.to_s
    assert_select 'select#workflow_run_workflow_version', count: 0
    # the title is taken from the crate if left blank, so the form's validation doesn't require it
    assert_select 'input#workflow_run_title[data-optional=true]'
    # the crate's license is used by default
    assert_select 'input#workflow_run_use_crate_license[checked=checked]'
  end

  test 'new for a workflow shows its versions' do
    login_as(@person)
    disable_authorization_checks { @workflow.save_as_new_version('new version') }

    get :new, params: { workflow_run: { workflow_id: @workflow.id } }

    assert_response :success
    assert_select 'select#workflow_run_workflow_id option[selected][value=?]', @workflow.id.to_s
    assert_select 'select#workflow_run_workflow_version' do
      assert_select 'option', count: 2
      assert_select 'option[selected][value=?]', '2', text: 'Version 2 (latest)'
    end
  end

  test 'new needs a login' do
    get :new

    assert_redirected_to workflow_runs_path
  end

  test "create takes the crate's license, as the form gives one" do
    login_as(@person)

    # the form always gives a license, the default one if it isn't changed
    with_config_value(:default_license, 'MIT') do
      post :create, params: { workflow_run: { workflow_id: @workflow.id, project_ids: [@person.projects.first.id],
                                              license: 'MIT', use_crate_license: '1' },
                              content_blobs: [crate_upload], policy_attributes: valid_sharing }
    end
    assert_equal 'CC-BY-4.0', assigns(:workflow_run).license

    post :create, params: { workflow_run: { workflow_id: @workflow.id, project_ids: [@person.projects.first.id],
                                            license: 'MIT', use_crate_license: '0' },
                            content_blobs: [crate_upload], policy_attributes: valid_sharing }
    assert_equal 'MIT', assigns(:workflow_run).license
  end

  test 'create' do
    login_as(@person)
    disable_authorization_checks { @workflow.save_as_new_version('new version') }

    assert_difference('WorkflowRun.count', 1) do
      assert_difference('ContentBlob.count', 1) do
        post :create, params: { workflow_run: { workflow_id: @workflow.id, workflow_version: 1,
                                                project_ids: [@person.projects.first.id] },
                                content_blobs: [crate_upload], policy_attributes: valid_sharing }
      end
    end

    run = assigns(:workflow_run)
    assert_redirected_to workflow_run_path(run)
    assert_equal @workflow, run.workflow
    assert_equal 1, run.workflow_version
    assert_equal 'Run of Sort lines', run.title
    assert_equal 'CompletedActionStatus', run.action_status
    assert_equal @person, run.contributor
    assert_equal 'workflow-run.crate.zip', run.content_blob.original_filename
    assert run.content_blob.file_exists?
    assert_includes @workflow.reload.workflow_runs, run
  end

  test 'create without a workflow' do
    login_as(@person)

    assert_difference('WorkflowRun.count', 1) do
      post :create, params: { workflow_run: { workflow_id: '', workflow_version: '2',
                                              project_ids: [@person.projects.first.id] },
                              content_blobs: [crate_upload], policy_attributes: valid_sharing }
    end

    run = assigns(:workflow_run)
    assert_redirected_to workflow_run_path(run)
    assert_nil run.workflow
    assert_nil run.workflow_version
    assert_equal 'Run of Sort lines', run.title
  end

  test 'show a run without a workflow' do
    run = FactoryBot.create(:public_workflow_run, workflow: nil)

    get :show, params: { id: run }

    assert_response :success
    assert_select 'dd .none_text', text: 'None'
    assert_select '#workflow-run-status .label-success', text: 'Completed'
  end

  test 'create with a title' do
    login_as(@person)

    post :create, params: { workflow_run: { workflow_id: @workflow.id, title: 'My run',
                                            project_ids: [@person.projects.first.id] },
                            content_blobs: [crate_upload], policy_attributes: valid_sharing }

    run = assigns(:workflow_run)
    assert_redirected_to workflow_run_path(run)
    assert_equal 'My run', run.title
    assert_equal @workflow.version, run.workflow_version
  end

  test "create rejects a crate that doesn't describe a run" do
    login_as(@person)

    assert_no_difference('WorkflowRun.count') do
      post :create, params: { workflow_run: { workflow_id: @workflow.id, project_ids: [@person.projects.first.id] },
                              content_blobs: [crate_upload('no-action.crate.zip')], policy_attributes: valid_sharing }
    end

    assert_response :success
    assert_select '#error_explanation', text: /it has no CreateAction/
  end

  test 'create needs a file' do
    login_as(@person)

    assert_no_difference('WorkflowRun.count') do
      post :create, params: { workflow_run: { workflow_id: @workflow.id, project_ids: [@person.projects.first.id] },
                              content_blobs: [{ data: '' }], policy_attributes: valid_sharing }
    end

    assert_response :success
    assert_equal 'Please select a file to upload or provide a URL to the data.', flash[:error]
  end

  test "can't create a run of a workflow that can't be seen" do
    login_as(@person)
    workflow = FactoryBot.create(:workflow, policy: FactoryBot.create(:private_policy))

    assert_no_difference('WorkflowRun.count') do
      post :create, params: { workflow_run: { workflow_id: workflow.id, project_ids: [@person.projects.first.id] },
                              content_blobs: [crate_upload], policy_attributes: valid_sharing }
    end

    assert_response :success
    assert_match(/not authorized to view the Workflow/, flash[:error])
  end

  test 'edit' do
    run = FactoryBot.create(:workflow_run, contributor: @person)
    login_as(@person)

    get :edit, params: { id: run }

    assert_response :success
  end

  test 'update changes only the metadata' do
    run = FactoryBot.create(:workflow_run, contributor: @person, workflow: @workflow)
    other_workflow = FactoryBot.create(:public_workflow)
    login_as(@person)

    patch :update, params: { id: run, workflow_run: { title: 'New title', workflow_id: other_workflow.id,
                                                      workflow_version: 2 } }

    assert_redirected_to workflow_run_path(run)
    run.reload
    assert_equal 'New title', run.title
    assert_equal @workflow, run.workflow
    assert_equal 1, run.workflow_version
  end

  test 'manage' do
    run = FactoryBot.create(:workflow_run, contributor: @person)
    login_as(@person)

    get :manage, params: { id: run }

    assert_response :success
  end

  test 'destroy deletes the DataFiles the run registered' do
    run = FactoryBot.create(:workflow_run, contributor: @person, projects: @person.projects,
                                           content_blob: FactoryBot.build(:nextflow_run_crate))
    run.register_data_files
    data_files = run.data_files.to_a
    assert_equal 21, data_files.length
    login_as(@person)

    assert_difference('DataFile.count', -21) do
      delete :destroy, params: { id: run }
    end
    assert_redirected_to workflow_runs_path
    refute data_files.any? { |df| DataFile.exists?(df.id) }
  end

  test 'destroy' do
    run = FactoryBot.create(:workflow_run, contributor: @person)
    login_as(@person)

    assert_difference('WorkflowRun.count', -1) do
      delete :destroy, params: { id: run }
    end

    assert_redirected_to workflow_runs_path
  end

  test 'disabled' do
    run = FactoryBot.create(:public_workflow_run)

    with_config_value(:workflow_runs_enabled, false) do
      get :show, params: { id: run }
      assert_redirected_to :root
    end

    with_config_value(:workflows_enabled, false) do
      get :index
      assert_redirected_to :root
    end
  end

  private

  def crate_upload(name = 'workflow-run.crate.zip')
    { data: fixture_file_upload("workflow_runs/#{name}", 'application/zip'), data_url: '' }
  end
end
