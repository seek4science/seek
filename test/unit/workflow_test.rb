require 'test_helper'
require 'minitest/mock'

class WorkflowTest < ActiveSupport::TestCase
  test 'validations' do
    workflow = FactoryBot.create :workflow
    workflow.title = ''

    assert !workflow.valid?

    workflow.reload
  end

  test "new workflow's version is 1" do
    workflow = FactoryBot.create :workflow
    assert_equal 1, workflow.version
  end

  test 'can create new version of workflow' do
    workflow = FactoryBot.create :workflow
    old_attrs = workflow.attributes

    disable_authorization_checks do
      workflow.save_as_new_version('new version')
    end

    assert_equal 1, old_attrs['version']
    assert_equal 2, workflow.version

    old_attrs.delete('version')
    new_attrs = workflow.attributes
    new_attrs.delete('version')

    old_attrs.delete('updated_at')
    new_attrs.delete('updated_at')

    old_attrs.delete('created_at')
    new_attrs.delete('created_at')

    assert_equal old_attrs, new_attrs
  end

  test 'sop association' do
    workflow = FactoryBot.create :workflow
    assert workflow.sops.empty?

    User.with_current_user(workflow.contributor.user) do
      assert_difference 'workflow.sops.count' do
        workflow.sops << FactoryBot.create(:sop, contributor:workflow.contributor)
      end
    end
  end

  test 'has uuid' do
    workflow = FactoryBot.create :workflow
    assert_not_nil workflow.uuid
  end

  test 'generates fresh RO-Crate for individual workflow' do
    workflow = FactoryBot.create(:cwl_workflow, license: 'MIT', other_creators: 'Jane Smith, John Smith')
    creator = FactoryBot.create(:person)
    workflow.creators << creator
    assert workflow.should_generate_crate?

    crate = workflow.ro_crate

    assert crate.main_workflow
    assert crate.main_workflow_diagram
    refute crate.main_workflow_cwl
    assert_equal 'Common Workflow Language', crate.main_workflow.programming_language['name']

    assert_equal Seek::License.find('MIT')&.url, crate.main_workflow['license']

    # authors = crate.main_workflow['creator'].map(&:name)
    # assert_includes authors, 'John Smith'
    # assert_includes authors, 'Jane Smith'
    # assert crate.author.detect { |a| a['identifier'] == URI.join(Seek::Config.site_base_host, "people/#{creator.id}").to_s }
    assert_equal Seek::Util.routes.project_url(workflow.projects.first.id),
                 crate.main_workflow['producer']['@id']
  end

  test 'plain-text creators in generated RO-Crate resolve to their Person entities' do
    workflow = FactoryBot.create(:cwl_workflow, other_creators: 'Fred Bloggs, Jane Smith')

    crate = workflow.ro_crate

    graph = JSON.parse(crate.metadata.generate)['@graph']
    main_workflow = graph.detect { |e| e['@id'] == crate.main_workflow.id }
    creator_ids = main_workflow['creator'].map { |ref| ref['@id'] }
    assert_includes creator_ids, '#Fred%20Bloggs'
    assert_includes creator_ids, '#Jane%20Smith'

    creator_ids.each do |id|
      person = graph.detect { |e| e['@id'] == id }
      assert person, "Creator reference #{id} does not match an entity in the crate"
      assert_equal 'Person', person['@type']
    end
    assert_equal 'Fred Bloggs', graph.detect { |e| e['@id'] == '#Fred%20Bloggs' }['name']
    assert_equal 'Jane Smith', graph.detect { |e| e['@id'] == '#Jane%20Smith' }['name']
  end

  test 'generated RO-Crate context defines the Bioschemas terms of linked items' do
    workflow = FactoryBot.create(:cwl_workflow)
    sop = FactoryBot.create(:public_sop)
    disable_authorization_checks { workflow.sops << sop }

    sop_decorator = Seek::BioSchema::ResourceDecorators::Sop

    crate = workflow.ro_crate

    json = JSON.parse(crate.metadata.generate)
    context = json['@context']
    assert_equal 2, context.length
    assert_equal ROCrate::Metadata::CONTEXT, context.first
    assert_equal sop_decorator::LAB_PROTOCOL_TYPE, context.last['LabProtocol']
    assert_equal sop_decorator::COMPUTATIONAL_TOOL_PROPERTY, context.last['computationalTool']
    assert_equal Seek::BioSchema::ResourceDecorators::Workflow::WORKFLOW_TYPE, context.last['ComputationalWorkflow']
    refute context.last.key?('@vocab')

    sop_entity = json['@graph'].detect { |e| e['@id'] == Seek::Util.routes.sop_url(sop) }
    assert sop_entity
    assert_equal 'LabProtocol', sop_entity['@type']
  end

  test 'RO-Crate generated from a basic RO-Crate keeps its own context' do
    workflow = FactoryBot.create(:generated_galaxy_ro_crate_workflow)
    assert workflow.should_generate_crate?

    context = nil
    workflow.ro_crate { |crate| context = crate.metadata.context }

    assert_equal 2, context.length
    assert_equal 'https://w3id.org/ro/crate/1.0/context', context.first
    assert_equal Seek::BioSchema::ResourceDecorators::Workflow::WORKFLOW_TYPE, context.last['ComputationalWorkflow']
    assert_equal Seek::BioSchema::ResourceDecorators::Workflow::INPUT_PROPERTY, context.last['input']
  end

  test 'adding Bioschemas terms keeps terms already defined in the RO-Crate context' do
    workflow = FactoryBot.create(:cwl_workflow)
    sop_decorator = Seek::BioSchema::ResourceDecorators::Sop
    crate = ROCrate::WorkflowCrate.new
    crate.metadata.context = [ROCrate::Metadata::CONTEXT, { 'LabProtocol' => 'http://example.com/LabProtocol' }]

    workflow.add_context_terms(crate, { 'LabProtocol' => sop_decorator::LAB_PROTOCOL_TYPE,
                                        'computationalTool' => sop_decorator::COMPUTATIONAL_TOOL_PROPERTY })
    assert_equal [ROCrate::Metadata::CONTEXT,
                  { 'LabProtocol' => 'http://example.com/LabProtocol' },
                  { 'computationalTool' => sop_decorator::COMPUTATIONAL_TOOL_PROPERTY }],
                 crate.metadata.context

    # all already defined, so nothing more is added
    workflow.add_context_terms(crate, { 'computationalTool' => sop_decorator::COMPUTATIONAL_TOOL_PROPERTY })
    assert_equal 3, crate.metadata.context.length
  end

  test 'generates fresh RO-Crate for workflow/diagram/abstract workflow' do
    workflow = FactoryBot.create(:generated_galaxy_ro_crate_workflow, other_creators: 'Jane Smith, John Smith')
    assert workflow.should_generate_crate?

    crate = workflow.ro_crate

    assert crate.main_workflow
    assert crate.main_workflow_diagram
    assert crate.main_workflow_cwl

    assert_equal 'Galaxy', crate.main_workflow.programming_language['name']
    assert_equal 'Common Workflow Language', crate.main_workflow_cwl.programming_language['name']
  end

  test 'serves existing RO-Crate for RO-Crate workflow' do
    with_config_value(:regenerate_workflow_ro_crates, false) do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, other_creators: 'Jane Smith, John Smith')
      refute workflow.should_generate_crate?

      crate = workflow.ro_crate

      assert_nil crate.author, 'Changes in SEEK should not be reflected in RO-Crate.'

      assert_not_equal crate.canonical_id, workflow.ro_crate.canonical_id
    end
  end

  test 'regenerates existing RO-Crate for RO-Crate workflow' do
    with_config_value(:regenerate_workflow_ro_crates, true) do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, other_creators: 'Jane Smith, John Smith')
      assert workflow.should_generate_crate?

      crate = workflow.ro_crate

      assert_equal ['Jane Smith', 'John Smith'], Array.wrap(crate.author).map { |author| author['name'] }.sort
      assert_equal workflow.ro_crate_url('ro_crate'), crate['url']
      # the uploaded crate's own content is kept
      assert crate.main_workflow
      assert crate.main_workflow_diagram
      assert_equal 'Galaxy', crate.main_workflow.programming_language['name']
    end
  end

  test 'regenerating an uploaded RO-Crate replacing all of the main workflow metadata' do
    with_config_values(regenerate_workflow_ro_crates: true, workflow_ro_crate_regeneration_strategy: 'replace_all') do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, title: 'SEEK title')
      assert_equal 'replace_all', workflow.ro_crate_regeneration_strategy

      main = workflow.ro_crate.main_workflow

      assert_equal '1-PreProcessing.ga', main.id
      assert_equal 'SEEK title', main['name']
      assert_equal seek_schema(workflow)['url'], main['url']
      # not given by SEEK, so kept
      assert_equal 'all_covid_tools.yaml', main['dependencies'].first['@id']
      assert_equal 'pp_wf.png', main['image']['@id']
      assert_equal seek_schema(workflow)['programmingLanguage']['@id'], main['programmingLanguage']['@id']
    end
  end

  test 'regenerating an uploaded RO-Crate replacing only the metadata describing the SEEK record' do
    with_config_values(regenerate_workflow_ro_crates: true, workflow_ro_crate_regeneration_strategy: 'replace_seek') do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, title: 'SEEK title')

      main = workflow.ro_crate.main_workflow

      assert_equal '1 - read pre-processing', main['name']
      assert_equal seek_schema(workflow)['url'], main['url']
      assert_equal '#galaxy', main['programmingLanguage']['@id']
      refute_nil main.crate.dereference('#galaxy')
    end
  end

  test 'regenerating an uploaded RO-Crate only adding missing metadata' do
    with_config_values(regenerate_workflow_ro_crates: true, workflow_ro_crate_regeneration_strategy: 'fill_missing') do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, title: 'SEEK title')

      main = workflow.ro_crate.main_workflow

      assert_equal '1 - read pre-processing', main['name']
      assert_equal '#galaxy', main['programmingLanguage']['@id']
      # missing from the uploaded crate
      assert_equal seek_schema(workflow)['url'], main['url']
    end
  end

  test 'regenerating an uploaded RO-Crate as a new crate' do
    with_config_values(regenerate_workflow_ro_crates: true, workflow_ro_crate_regeneration_strategy: 'new_crate') do
      workflow = FactoryBot.create(:existing_galaxy_ro_crate_workflow, title: 'SEEK title')

      crate = workflow.ro_crate
      main = crate.main_workflow

      assert_equal '1-PreProcessing.ga', main.id
      assert_equal 'SEEK title', main['name']
      assert_nil main['dependencies']
      assert_nil crate.dereference('README.md'), 'files should not be described by the uploaded metadata'
      assert_equal 'pp_wf.png', crate.main_workflow_diagram.id

      # the uploaded files are all still in the crate
      Zip::File.open(workflow.ro_crate_zip) do |zip|
        assert_equal %w[1-PreProcessing.ga README.md all_covid_tools.yaml pp_wf.png ro-crate-metadata.json
                        ro-crate-preview.html],
                     (zip.entries.map(&:name) - ['ro-crate-metadata.jsonld']).sort
        metadata = JSON.parse(zip.read('ro-crate-metadata.json'))
        assert_equal 'SEEK title', metadata['@graph'].detect { |e| e['@id'] == '1-PreProcessing.ga' }['name']
      end
    end
  end

  test 'workflows not uploaded as an RO-Crate only have missing metadata added' do
    with_config_values(regenerate_workflow_ro_crates: true, workflow_ro_crate_regeneration_strategy: 'new_crate') do
      assert_equal 'fill_missing', FactoryBot.create(:cwl_workflow).ro_crate_regeneration_strategy
      assert_equal 'fill_missing', FactoryBot.create(:generated_galaxy_ro_crate_workflow).ro_crate_regeneration_strategy
    end
  end

  test 'can get and set source URL' do
    workflow = FactoryBot.create(:workflow)

    assert_no_difference('AssetLink.count') do
      workflow.source_link_url = 'https://github.com/seek4science/cool-workflow'
    end

    assert_difference('AssetLink.count', 1) do
      disable_authorization_checks { workflow.save! }
    end

    assert_equal 'https://github.com/seek4science/cool-workflow', workflow.source_link_url
  end

  test 'can clear source URL' do
    workflow = FactoryBot.create(:workflow, source_link_url: 'https://github.com/seek4science/cool-workflow')
    assert workflow.source_link
    assert workflow.source_link_url

    assert_no_difference('AssetLink.count') do
      workflow.source_link_url = nil
    end

    assert_difference('AssetLink.count', -1) do
      disable_authorization_checks { workflow.save! }
    end

    assert_nil workflow.reload.source_link
    assert_nil workflow.reload.source_link_url
  end

  test 'generates RO-Crate and diagram for workflow/abstract workflow' do
    workflow = FactoryBot.create(:generated_galaxy_no_diagram_ro_crate_workflow)
    assert workflow.should_generate_crate?
    crate = nil

    crate = workflow.ro_crate

    assert crate.main_workflow
    assert crate.main_workflow_diagram
    assert crate.main_workflow_cwl
  end

  test 'generates RO-Crate and gracefully handles diagram error for workflow/abstract workflow' do
    bad_generator = Minitest::Mock.new
    def bad_generator.write_graph(struct)
      raise 'oh dear'
    end

    Seek::WorkflowExtractors::CWLDotGenerator.stub :new, bad_generator do
      workflow = FactoryBot.create(:generated_galaxy_no_diagram_ro_crate_workflow)
      assert workflow.should_generate_crate?
      crate = nil

      crate = workflow.ro_crate

      assert crate.main_workflow
      refute crate.main_workflow_diagram
      assert crate.main_workflow_cwl
    end
  end

  test 'create a workflow using a workflow class that does not have an extractor' do
    workflow_class = WorkflowClass.create(title: 'New Type', key: 'newtype')
    workflow = FactoryBot.create(:workflow, workflow_class: workflow_class)

    assert workflow.valid?
  end

  test 'creates life monitor submission job on create if tests present' do
    workflow = nil
    with_config_value(:life_monitor_enabled, true) do
      assert_enqueued_with(job: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:workflow_with_tests, uuid: '86da0a30-d2cd-013a-a07d-000c29a94011',
                           policy: FactoryBot.create(:public_policy))
        assert workflow.latest_version.has_tests?
        assert workflow.can_download?(nil)
      end

      VCR.use_cassette('life_monitor/get_token') do
        VCR.use_cassette('life_monitor/non_existing_workflow_get') do
          VCR.use_cassette('life_monitor/submit_workflow') do
            assert_nothing_raised do
              User.current_user = workflow.contributor.user
              LifeMonitorSubmissionJob.perform_now(workflow.latest_version)
            end
          end
        end
      end
    end
  end

  test 'creates life monitor submission job on create if tests present for git workflow' do
    workflow = nil
    with_config_value(:life_monitor_enabled, true) do
      assert_enqueued_with(job: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:ro_crate_git_workflow_with_tests, uuid: '86da0a30-d2cd-013a-a07d-000c29a94011',
                           policy: FactoryBot.create(:public_policy))
        assert workflow.latest_git_version.has_tests?
        assert workflow.can_download?(nil)
      end

      VCR.use_cassette('life_monitor/get_token') do
        VCR.use_cassette('life_monitor/non_existing_workflow_get') do
          VCR.use_cassette('life_monitor/submit_workflow') do
            assert_nothing_raised do
              User.current_user = workflow.contributor.user
              LifeMonitorSubmissionJob.perform_now(workflow.latest_version)
            end
          end
        end
      end
    end
  end

  test 'does not create life monitor submission job if life monitor disabled' do
    with_config_value(:life_monitor_enabled, false) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:workflow_with_tests, policy: FactoryBot.create(:public_policy))
        assert workflow.latest_version.has_tests?
        assert workflow.can_download?(nil)
      end
    end
  end

  test 'does not create life monitor submission job if no tests' do
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:generated_galaxy_no_diagram_ro_crate_workflow, policy: FactoryBot.create(:public_policy))
        refute workflow.latest_version.has_tests?
        assert workflow.can_download?(nil)
      end
    end
  end

  test 'does not create life monitor submission job if no tests in git workflow' do
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:ro_crate_git_workflow, policy: FactoryBot.create(:public_policy))
        refute workflow.latest_version.has_tests?
        assert workflow.can_download?(nil)
      end
    end
  end

  test 'does not create life monitor submission job if workflow not publicly accessible' do
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:workflow_with_tests, policy: FactoryBot.create(:private_policy))
        assert workflow.latest_version.has_tests?
        refute workflow.can_download?(nil)
      end
    end
  end

  test 'creates lifemonitor submission job on update if workflow made public' do
    workflow = nil
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        workflow = FactoryBot.create(:workflow_with_tests, uuid: '86da0a30-d2cd-013a-a07d-000c29a94011', policy: FactoryBot.create(:private_policy))
        User.current_user = workflow.contributor.user
        assert workflow.latest_version.has_tests?
        refute workflow.can_download?(nil)
      end

      assert_enqueued_with(job: LifeMonitorSubmissionJob) do
        workflow.policy = FactoryBot.create(:public_policy)
        disable_authorization_checks { workflow.save! }
        assert workflow.latest_version.has_tests?
        assert workflow.can_download?(nil)
      end

      VCR.use_cassette('life_monitor/get_token') do
        VCR.use_cassette('life_monitor/non_existing_workflow_get') do
          VCR.use_cassette('life_monitor/submit_workflow') do
            assert_nothing_raised do
              LifeMonitorSubmissionJob.perform_now(workflow.latest_version)
            end
          end
        end
      end
    end
  end

  test 'does not resubmit if workflow is already on life monitor' do
    workflow = FactoryBot.create(:workflow_with_tests, uuid: '86da0a30-d2cd-013a-a07d-000c29a94011', policy: FactoryBot.create(:public_policy))

    VCR.use_cassette('life_monitor/get_token') do
      VCR.use_cassette('life_monitor/existing_workflow_get') do
        # If it actually submitted here it would raise a VCR exception since we haven't loaded the `submit_workflow` tape
        assert_nothing_raised do
          LifeMonitorSubmissionJob.perform_now(workflow.latest_version)
        end
      end
    end
  end

  test 'test_status is not carried over to new versions' do
    workflow = FactoryBot.create(:workflow_with_tests)
    disable_authorization_checks { workflow.update_test_status(:all_passing) }
    v1 = workflow.find_version(1)
    assert_equal :all_passing, v1.test_status
    assert_equal :all_passing, workflow.reload.test_status

    disable_authorization_checks do
      workflow.save_as_new_version('new version')
    end

    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.test_status
    assert_equal :all_passing, v1.test_status
  end

  test 'update test status' do
    # Default latest version
    workflow = FactoryBot.create(:workflow_with_tests, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing) }
    assert_equal :all_failing, workflow.reload.test_status
    assert_nil v1.test_status
    assert_equal :all_failing, v2.reload.test_status

    # Explicit latest version
    workflow = FactoryBot.create(:workflow_with_tests, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing, 2) }
    assert_equal :all_failing, workflow.reload.test_status
    assert_nil v1.reload.test_status
    assert_equal :all_failing, v2.reload.test_status

    # Explicit non-latest version
    workflow = FactoryBot.create(:workflow_with_tests, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing, 1) }
    assert_nil workflow.reload.test_status
    assert_equal :all_failing, v1.reload.test_status
    assert_nil v2.reload.test_status
  end

  test 'test_status is not carried over to new git versions' do
    workflow = FactoryBot.create(:ro_crate_git_workflow)
    disable_authorization_checks { workflow.update_test_status(:all_passing) }
    v1 = workflow.find_version(1)
    assert_equal :all_passing, v1.test_status
    assert_equal :all_passing, workflow.reload.test_status

    disable_authorization_checks do
      s = workflow.save_as_new_git_version(ref: 'refs/heads/master')
      assert s
    end

    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.test_status
    assert_equal :all_passing, v1.test_status
  end

  test 'test_status is preserved when freezing git versions' do
    workflow = FactoryBot.create(:local_ro_crate_git_workflow_with_tests)

    disable_authorization_checks { workflow.update_test_status(:all_passing) }
    v1 = workflow.find_version(1)
    v1.update_column(:mutable, true)
    v1.reload
    assert_equal :all_passing, v1.test_status
    assert_equal :all_passing, workflow.reload.test_status
    assert v1.mutable?

    disable_authorization_checks do
      v1.lock
    end

    refute v1.mutable?
    assert_equal :all_passing, v1.test_status
    assert_equal :all_passing, workflow.reload.test_status
  end

  test 'update test status for git versioned workflows' do
    # Default latest version
    workflow = FactoryBot.create(:local_ro_crate_git_workflow, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_git_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing) }
    assert_equal :all_failing, workflow.reload.test_status
    assert_nil v1.test_status
    assert_equal :all_failing, v2.reload.test_status

    # Explicit latest version
    workflow = FactoryBot.create(:local_ro_crate_git_workflow, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_git_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing, 2) }
    assert_equal :all_failing, workflow.reload.test_status
    assert_nil v1.reload.test_status
    assert_equal :all_failing, v2.reload.test_status

    # Explicit non-latest version
    workflow = FactoryBot.create(:local_ro_crate_git_workflow, test_status: nil)
    v1 = workflow.find_version(1)
    disable_authorization_checks { workflow.save_as_new_git_version }
    v2 = workflow.find_version(2)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    disable_authorization_checks { workflow.update_test_status(:all_failing, 1) }
    assert_nil workflow.reload.test_status
    assert_equal :all_failing, v1.reload.test_status
    assert_nil v2.reload.test_status
  end

  test 'updating test status does not trigger life monitor submission job' do
    workflow = FactoryBot.create(:workflow_with_tests, policy: FactoryBot.create(:public_policy), test_status: nil)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        disable_authorization_checks { workflow.update_test_status(:all_failing) }
      end
    end
  end

  test 'updating other workflow fields does trigger life monitor submission job' do
    workflow = FactoryBot.create(:workflow_with_tests, policy: FactoryBot.create(:public_policy), test_status: nil)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    with_config_value(:life_monitor_enabled, true) do
      assert_enqueued_jobs(1, only: LifeMonitorSubmissionJob) do
        disable_authorization_checks { workflow.update!(title: 'something') }
      end
    end
  end

  test 'updating test status does not trigger life monitor submission job for git workflow' do
    workflow = FactoryBot.create(:local_ro_crate_git_workflow_with_tests, policy: FactoryBot.create(:public_policy), test_status: nil)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    with_config_value(:life_monitor_enabled, true) do
      assert_no_enqueued_jobs(only: LifeMonitorSubmissionJob) do
        disable_authorization_checks { workflow.update_test_status(:all_failing) }
      end
    end
  end

  test 'updating other workflow fields does trigger life monitor submission job for git workflow' do
    workflow = FactoryBot.create(:local_ro_crate_git_workflow_with_tests, policy: FactoryBot.create(:public_policy), test_status: nil)
    assert_nil workflow.reload.test_status
    assert_nil workflow.latest_version.reload.test_status
    with_config_value(:life_monitor_enabled, true) do
      assert_enqueued_jobs(1, only: LifeMonitorSubmissionJob) do
        disable_authorization_checks { workflow.update!(title: 'something') }
      end
    end
  end

  test 'changing main workflow path refreshes internals structure' do
    workflow = FactoryBot.create(:local_git_workflow)
    v = workflow.git_version

    disable_authorization_checks do
      v.refresh_internals
      v.save!
      v.add_file('1-PreProcessing.ga', open_fixture_file('workflows/1-PreProcessing.ga'))
    end

    assert_equal 'concat_two_files.ga', v.main_workflow_path
    assert_equal 2, v.inputs.count
    assert_equal 1, v.steps.count
    assert_equal 1, v.outputs.count

    disable_authorization_checks do
      v.main_workflow_path = '1-PreProcessing.ga'
      assert v.main_workflow_path_changed?
      v.save!
    end

    assert_equal '1-PreProcessing.ga', v.main_workflow_path
    assert_equal 2, v.inputs.length
    assert_equal 15, v.steps.length
    assert_equal 31, v.outputs.length
  end

  test 'setting main workflow path for first time refreshes internals structure' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow)
    v = workflow.git_version

    assert_nil v.main_workflow_path

    disable_authorization_checks do
      v.main_workflow_path = 'concat_two_files.ga'
      assert v.main_workflow_path_changed?
      v.save!
    end

    assert_equal 'concat_two_files.ga', v.main_workflow_path
    assert_equal 2, v.inputs.length
    assert_equal 1, v.steps.length
    assert_equal 1, v.outputs.length
  end

  test 'changing diagram path clears the cached diagram' do
    workflow = FactoryBot.create(:local_git_workflow)
    v = workflow.git_version
    original_diagram = v.diagram
    assert original_diagram

    disable_authorization_checks do
      v.add_file('new-diagram.png', open_fixture_file('file_picture.png'))
    end

    assert_equal 'diagram.png', v.diagram_path
    assert original_diagram.exists?
    assert_equal 32248, original_diagram.size

    disable_authorization_checks do
      v.diagram_path = 'new-diagram.png'
      assert v.diagram_path_changed?
      v.save!
    end

    assert_equal 'new-diagram.png', v.diagram_path
    refute v.diagram_exists?
    new_diagram = v.diagram

    assert new_diagram.exists?
    assert_equal 2728, new_diagram.size
  end

  test 'adding diagram path clears the cached auto-generated diagram' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow,
                       workflow_class: WorkflowClass.find_by_key('cwl') || FactoryBot.create(:cwl_workflow_class))

    v = workflow.git_version
    disable_authorization_checks do
      v.main_workflow_path = 'Concat_two_files.cwl'
      v.save!
    end

    assert v.can_render_diagram?
    original_diagram = v.diagram # Generates a diagram from the CWL
    assert original_diagram

    disable_authorization_checks do
      v.add_file('new-diagram.png', open_fixture_file('file_picture.png'))
    end

    assert_nil v.diagram_path, 'Diagram path should not be set, it is generated.'
    assert original_diagram.exists?
    original_size = original_diagram.size
    assert original_size > 100
    assert original_size < 50000
    original_sha1sum = original_diagram.sha1sum

    disable_authorization_checks do
      v.diagram_path = 'new-diagram.png'
      assert v.diagram_path_changed?
      v.save!
    end

    assert_equal 'new-diagram.png', v.diagram_path
    refute v.diagram_exists?
    new_diagram = v.diagram

    assert new_diagram.exists?
    assert_equal 2728, new_diagram.size
    assert_not_equal original_sha1sum, new_diagram.sha1sum
  end


  test 'removing diagram path reverts to the auto-generated diagram' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow,
                       workflow_class: WorkflowClass.find_by_key('cwl') || FactoryBot.create(:cwl_workflow_class))

    v = workflow.git_version
    disable_authorization_checks do
      v.main_workflow_path = 'Concat_two_files.cwl'
      v.diagram_path = 'diagram.png'
      v.save!
    end

    v = workflow.git_version
    original_diagram = v.diagram
    assert original_diagram

    disable_authorization_checks do
      v.add_file('new-diagram.png', open_fixture_file('file_picture.png'))
    end

    assert_equal 'diagram.png', v.diagram_path
    assert original_diagram.exists?
    assert_equal 32248, original_diagram.size
    original_sha1sum = original_diagram.sha1sum

    disable_authorization_checks do
      v.diagram_path = nil
      assert v.diagram_path_changed?
      v.save!
    end

    assert_nil v.diagram_path
    refute v.diagram_exists?
    assert v.can_render_diagram?
    new_diagram = v.diagram # Generates diagram

    assert new_diagram.exists?
    assert new_diagram.size > 100
    assert new_diagram.size < 50000
    assert_not_equal original_sha1sum, new_diagram.sha1sum
  end

  test 'generates RO-Crate for workflow with auto-generated diagram' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow,
                       workflow_class: WorkflowClass.find_by_key('cwl') || FactoryBot.create(:cwl_workflow_class))

    v = workflow.git_version
    disable_authorization_checks do
      v.main_workflow_path = 'Concat_two_files.cwl'
      v.save!
    end

    v = workflow.git_version
    original_diagram = v.diagram
    assert original_diagram
    assert_nil v.diagram_path, 'Diagram path should not be set, it is generated.'

    assert_nothing_raised do
      crate = workflow.ro_crate
      assert crate.main_workflow
      assert crate.main_workflow_diagram
      assert_equal original_diagram.size, crate.main_workflow_diagram.content_size
    end
  end

  test 'search terms for git workflows' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow, workflow_class: FactoryBot.create(:unextractable_workflow_class))

    v = nil
    disable_authorization_checks do
      v = workflow.git_version
      c = v.add_files(
        [['main.ga', StringIO.new('{ "a_galaxy_workflow" : true, "Yes" : "yep", "OK" : "yep", "Cool" : "yep" } ')],
         ['README.md', StringIO.new('unique_string_banana a b c d e')],
         ['LICENSE', StringIO.new('unique_string_grapefruit f g h i j k')]])
      v.main_workflow_path = 'main.ga'
      v.commit = c
      v.save!
    end

    terms = v.search_terms

    assert(terms.any? { |t| t.include?('a_galaxy_workflow') })
    assert(terms.any? { |t| t.include?('unique_string_banana') })
    refute(terms.any? { |t| t.include?('unique_string_grapefruit') })
  end

  test 'updating workflow synchronizes metadata on git version' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow, workflow_class: FactoryBot.create(:unextractable_workflow_class))
    assert workflow.git_version.mutable
    disable_authorization_checks do
      workflow.update!(title: 'new title')
      assert_equal 'new title', workflow.reload.title
      assert_equal 'new title', workflow.git_version.reload.title
    end
  end

  test 'updating workflow synchronizes metadata on immutable git version' do
    workflow = FactoryBot.create(:annotationless_local_git_workflow, workflow_class: FactoryBot.create(:unextractable_workflow_class))
    disable_authorization_checks do
      workflow.git_version.lock
      refute workflow.git_version.mutable
      workflow.update!(title: 'new title')
      assert_equal 'new title', workflow.reload.title
      assert_equal 'new title', workflow.git_version.reload.title
    end
  end

  test 'tags and ontology annotations in json api' do
    FactoryBot.create(:topics_controlled_vocab) unless SampleControlledVocab::SystemVocabs.topics_controlled_vocab
    FactoryBot.create(:operations_controlled_vocab) unless SampleControlledVocab::SystemVocabs.operations_controlled_vocab

    user = FactoryBot.create(:user)

    workflow = User.with_current_user(user) do
      FactoryBot.create(:max_workflow, contributor: user.person)
    end

    json = WorkflowSerializer.new(workflow).as_json

    assert_equal ["Workflow-tag1", "Workflow-tag2", "Workflow-tag3", "Workflow-tag4", "Workflow-tag5"], json[:tags]

    assert_equal [{label:'Clustering', identifier: 'http://edamontology.org/operation_3432'}], json[:operation_annotations]
    assert_equal [{label:'Chemistry', identifier: 'http://edamontology.org/topic_3314'}], json[:topic_annotations]
  end

  test 'ontology annotation properties'do
    wf = FactoryBot.create(:workflow)

    assert wf.supports_controlled_vocab_annotations?
    assert wf.supports_controlled_vocab_annotations?(:topics)
    assert wf.supports_controlled_vocab_annotations?(:operations)
    refute wf.supports_controlled_vocab_annotations?(:data_formats)
    refute wf.supports_controlled_vocab_annotations?(:data_types)

    assert wf.respond_to?(:topic_annotations)
    assert wf.respond_to?(:operation_annotations)
    refute wf.respond_to?(:data_format_annotations)
    refute wf.respond_to?(:data_type_annotations)
  end

  test 'associate tools with workflow' do
    wf = FactoryBot.create(:workflow)

    assert_difference('BioToolsLink.count', 3) do
      wf.tools_attributes = [
        { bio_tools_id: 'thing-doer', name: 'ThingDoer'},
        { bio_tools_id: 'database-accessor', name: 'DatabaseAccessor'},
        { bio_tools_id: 'ruby', name: 'Ruby'}
      ]

      disable_authorization_checks { wf.save! }
      assert_equal %w[database-accessor ruby thing-doer],
                   wf.bio_tools_links.pluck(:bio_tools_id).sort
    end
  end

  test 'associating tools with workflow does not create duplicate annotation records' do
    wf = FactoryBot.create(:workflow)
    disable_authorization_checks do
      wf.tools_attributes = [
        { bio_tools_id: 'thing-doer', name: 'ThingDoer'},
        { bio_tools_id: 'database-accessor', name: 'DatabaseAccessor'},
        { bio_tools_id: 'python', name: 'Python'},
        { bio_tools_id: 'ruby', name: 'Ruby'}
      ]
      wf.save!
    end
    thing_doer = wf.bio_tools_links.where(bio_tools_id: 'thing-doer').first
    orig_id = thing_doer.id

    assert_difference('BioToolsLink.count', -1, 'should have removed redundant annotation') do
      wf.tools_attributes = [
        { bio_tools_id: 'thing-doer', name: 'ThingDoer!!!'},
        { bio_tools_id: 'database-accessor', name: 'DatabaseAccessor'},
        { bio_tools_id: 'javascript', name: 'JavaScript'}
      ]

      disable_authorization_checks { wf.save! }
      assert_includes wf.bio_tools_link_ids, orig_id
      assert_equal 'ThingDoer!!!', thing_doer.reload.name, 'Should update name of tool'
      assert_equal %w[database-accessor javascript thing-doer],
                   wf.bio_tools_links.pluck(:bio_tools_id).sort
    end
  end

  test 'cannot delete workflow with doi' do
    workflow = FactoryBot.create(:workflow)
    v = workflow.latest_version
    User.with_current_user(workflow.contributor.user) do
      assert workflow.state_allows_delete?
      assert workflow.can_delete?

      assert v.update(doi: '10.81082/dev-workflowhub.workflow.136.1')

      refute workflow.state_allows_delete?
      refute workflow.can_delete?
    end
  end

  test 'cannot delete git workflow with doi' do
    workflow = FactoryBot.create(:local_git_workflow)
    v = workflow.git_version
    User.with_current_user(workflow.contributor.user) do
      assert workflow.state_allows_delete?
      assert workflow.can_delete?

      assert v.update(doi: '10.81082/dev-workflowhub.workflow.136.1')

      refute workflow.state_allows_delete?
      refute workflow.can_delete?
    end
  end

  test 'sets deleted_contributor after contributor deleted' do
    workflow = FactoryBot.create(:local_git_workflow)
    assert_nil workflow.deleted_contributor
    refute workflow.has_deleted_contributor?

    disable_authorization_checks do
      workflow.contributor.destroy!
    end

    workflow.reload
    assert workflow.deleted_contributor
    assert workflow.has_deleted_contributor?
  end

  test 'sets maturity level' do
    workflow = FactoryBot.create(:local_git_workflow)
    disable_authorization_checks do
      workflow.maturity_level = :released
      assert workflow.save
      assert_equal :released, workflow.maturity_level

      workflow.maturity_level = :work_in_progress
      assert workflow.save
      assert_equal :work_in_progress, workflow.maturity_level

      workflow.maturity_level = :deprecated
      assert workflow.save
      assert_equal :deprecated, workflow.maturity_level

      workflow.maturity_level = :something
      assert workflow.save
      assert_nil workflow.maturity_level
    end
  end

  test 'can get and set execution instance URL' do
    workflow = FactoryBot.create(:workflow)

    assert_no_difference('AssetLink.count') do
      workflow.execution_instance_url = 'https://mygalaxy.instance/'
    end

    assert_difference('AssetLink.count', 1) do
      disable_authorization_checks { workflow.save! }
    end

    assert_equal 'https://mygalaxy.instance/', workflow.execution_instance_url
  end

  test 'can clear execution instance URL' do
    workflow = FactoryBot.create(:workflow, execution_instance_url: 'https://mygalaxy.instance/')
    assert workflow.execution_instance
    assert workflow.execution_instance_url

    assert_no_difference('AssetLink.count') do
      workflow.execution_instance_url = nil
    end

    assert_difference('AssetLink.count', -1) do
      disable_authorization_checks { workflow.save! }
    end

    assert_nil workflow.reload.execution_instance
    assert_nil workflow.reload.execution_instance_url
  end

  test 'can_run?' do
    assert FactoryBot.create(:generated_galaxy_ro_crate_workflow, policy: FactoryBot.create(:public_policy)).can_run?
    assert FactoryBot.create(:generated_galaxy_ro_crate_workflow, policy: FactoryBot.create(:public_policy), execution_instance_url: 'https://mygalaxy.instance/').can_run?
    assert FactoryBot.create(:generated_galaxy_ro_crate_workflow, policy: FactoryBot.create(:public_policy)).can_run?('https://another.galaxy.instance/')
    refute FactoryBot.create(:generated_galaxy_ro_crate_workflow, policy: FactoryBot.create(:private_policy)).can_run?
    refute FactoryBot.create(:cwl_workflow, policy: FactoryBot.create(:public_policy)).can_run?
  end

  test 'run_url' do
    # Using default
    with_config_value(:galaxy_instance_default, 'http://default-galaxy-instance.com') do
      default = FactoryBot.create(:generated_galaxy_ro_crate_workflow)
      trs_url = URI.encode_www_form_component("http://localhost:3000/ga4gh/trs/v2/tools/#{default.id}/versions/1")
      assert_equal "http://default-galaxy-instance.com/workflows/trs_import?trs_url=#{trs_url}&run_form=true", default.run_url
    end

    # With explicit execution instance
    workflow = FactoryBot.create(:generated_galaxy_ro_crate_workflow, execution_instance_url: 'https://mygalaxy.instance/')
    trs_url = URI.encode_www_form_component("http://localhost:3000/ga4gh/trs/v2/tools/#{workflow.id}/versions/1")
    assert_equal "https://mygalaxy.instance/workflows/trs_import?trs_url=#{trs_url}&run_form=true", workflow.run_url

    # Versions
    disable_authorization_checks do
      workflow.save_as_new_version('new version')
    end
    v2_trs_url = URI.encode_www_form_component("http://localhost:3000/ga4gh/trs/v2/tools/#{workflow.id}/versions/2")
    assert_equal "https://mygalaxy.instance/workflows/trs_import?trs_url=#{v2_trs_url}&run_form=true", workflow.run_url
    assert_equal "https://mygalaxy.instance/workflows/trs_import?trs_url=#{trs_url}&run_form=true", workflow.find_version(1).run_url

    # With explicitly provided execution base url
    workflow = FactoryBot.create(:generated_galaxy_ro_crate_workflow)
    trs_url = URI.encode_www_form_component("http://localhost:3000/ga4gh/trs/v2/tools/#{workflow.id}/versions/1")
    run_url = workflow.run_url('https://another.galaxy.instance/')
    assert_equal "https://another.galaxy.instance/workflows/trs_import?trs_url=#{trs_url}&run_form=true", run_url

    # Galaxy instance with sub-URI
    workflow = FactoryBot.create(:generated_galaxy_ro_crate_workflow, execution_instance_url: 'https://mygalaxy.instance/galaxy/')
    trs_url = URI.encode_www_form_component("http://localhost:3000/ga4gh/trs/v2/tools/#{workflow.id}/versions/1")
    assert_equal "https://mygalaxy.instance/galaxy/workflows/trs_import?trs_url=#{trs_url}&run_form=true", workflow.run_url

    # Not supported for non-galaxy currently
    assert_nil FactoryBot.create(:cwl_workflow, policy: FactoryBot.create(:public_policy)).run_url
  end

  test 'applies instance default policy' do
    admin = FactoryBot.create(:project_administrator)
    project = admin.projects.first
    disable_authorization_checks do
      project.default_policy = FactoryBot.create(:private_policy)
      project.use_default_policy = false
      project.save!
      project.default_policy.permissions << Permission.new(contributor: admin, access_type: Policy::MANAGING)
    end

    with_config_value(:default_all_visitors_access_type, Policy::ACCESSIBLE) do
      workflow = FactoryBot.create(:workflow, projects: [project])
      policy = workflow.policy
      assert_equal Policy::ACCESSIBLE, policy.access_type
      assert_equal 0, policy.permissions.count
    end
  end

  test 'applies project default policy' do
    admin = FactoryBot.create(:project_administrator)
    project = admin.projects.first
    disable_authorization_checks do
      project.default_policy = FactoryBot.create(:private_policy)
      project.use_default_policy = true
      project.save!
      project.default_policy.permissions << Permission.new(contributor: admin, access_type: Policy::MANAGING)
    end

    with_config_value(:default_all_visitors_access_type, Policy::ACCESSIBLE) do
      workflow = FactoryBot.create(:workflow, projects: [project])
      policy = workflow.policy
      assert_equal Policy::NO_ACCESS, policy.access_type
      assert_equal 1, policy.permissions.count
      assert_equal admin, policy.permissions.first.contributor
      assert_equal Policy::MANAGING, policy.permissions.first.access_type
    end
  end

  test 'does not apply project default policy if it does not exist' do
    admin = FactoryBot.create(:project_administrator)
    project = admin.projects.first
    disable_authorization_checks do
      project.use_default_policy = true
      project.save!
    end
    assert_nil project.default_policy

    with_config_value(:default_all_visitors_access_type, Policy::ACCESSIBLE) do
      workflow = FactoryBot.create(:workflow, projects: [project])
      policy = workflow.policy
      assert_equal Policy::ACCESSIBLE, policy.access_type
      assert_equal 0, policy.permissions.count
    end
  end

  test 'ignores blank value when setting disciplines' do
    FactoryBot.create(:disciplines_controlled_vocab) unless SampleControlledVocab::SystemVocabs.disciplines_controlled_vocab

    workflow = FactoryBot.create(:workflow)
    User.with_current_user(workflow.contributor.user) do
      workflow.discipline_annotations = ['', 'Physics and Astronomy']
      assert workflow.save
    end

    assert_equal ['Physics and Astronomy'], workflow.reload.discipline_annotation_labels
  end

  test 'sets datePublished in RO-Crate metadata' do
    time = Time.zone.local(2024, 9, 15, 12, 0, 0)
    travel_to(time) do
      assert_equal time, FactoryBot.create(:cwl_workflow).ro_crate['datePublished'],
                   'Should set datePublished to current time'
    end

    assert_equal '2021-03-31 15:01:47 UTC', FactoryBot.create(:remote_git_workflow).ro_crate['datePublished'].utc.to_s,
                 'Should set datePublished to time of git commit'
  end

  test 'sets contentUrl in RO-Crate metadata' do
    workflow = FactoryBot.create(:local_git_workflow)
    disable_authorization_checks do
      gv = workflow.git_version
      c = gv.add_file('concat_two_files.cwl', StringIO.new(SecureRandom.random_bytes(50)))
      gv.update_column(:commit, c)
      gv.abstract_cwl_path = 'concat_two_files.cwl'
      gv.save!
    end

    assert workflow.ro_crate.main_workflow.present?
    assert_equal "http://localhost:3000/workflows/#{workflow.id}/git/1/download/concat_two_files.ga",
                 workflow.ro_crate.main_workflow.properties[:contentUrl]

    assert workflow.ro_crate.main_workflow_diagram.present?
    assert_equal "http://localhost:3000/workflows/#{workflow.id}/git/1/download/diagram.png",
                 workflow.ro_crate.main_workflow_diagram.properties[:contentUrl]

    assert workflow.ro_crate.main_workflow_cwl.present?
    assert_equal "http://localhost:3000/workflows/#{workflow.id}/git/1/download/concat_two_files.cwl",
                 workflow.ro_crate.main_workflow_cwl.properties[:contentUrl]
  end

  private

  def seek_schema(workflow)
    Seek::BioSchema::Serializer.new(workflow).json_representation
  end

end
