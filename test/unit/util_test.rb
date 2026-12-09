require 'test_helper'
require 'minitest/mock'

class UtilTest < ActiveSupport::TestCase

  def teardown
    Seek::Util.clear_cached
  end

  test 'creatable types' do
    expected = [Collection, DataFile, Document, FileTemplate, Model, ObservationUnit, Placeholder, Presentation, 
Publication, Sample, Sop, Assay, Investigation, Study, Event, SampleType, Strain, Workflow, WorkflowRun, Template]

    types = with_config_value :isa_json_compliance_enabled, true do
      Seek::Util.user_creatable_types
    end

    # first as strings for more readable failed assertion message
    assert_equal expected.map(&:to_s).sort, types.map(&:to_s).sort

    # double check they are actual types
    assert_equal expected.sort_by(&:to_s), types.sort_by(&:to_s)
  end

  test 'authorized types' do

    expected = [Assay, Collection, DataFile, Document, Event, FileTemplate, Investigation, Model, ObservationUnit, Placeholder, Presentation, Publication, Sample, Sop, Strain, Study, Workflow, WorkflowRun, Template, SampleType].map(&:name).sort
    actual = with_config_value :isa_json_compliance_enabled, true do
      Seek::Util.authorized_types.map(&:name).sort
    end

    assert_equal expected, actual
  end

  test 'rdf capable types' do
    types = Seek::Util.rdf_capable_types
    expected = %w[Collection DataFile Document Event HumanDisease Institution Organism Person Presentation Programme
                  Project Publication Sample Sop Workflow WorkflowRun]
    assert_equal expected, types.collect(&:name).sort
  end

  test 'searchable types' do
    expected = [Assay, Collection, DataFile, Document, Event, FileTemplate, HumanDisease, Institution, Investigation, ISATag,
Model, ObservationUnit, Organism, Person, Placeholder, Presentation, Programme, Project, Publication, Sample, SampleType, Sop, Strain, Study, Workflow, WorkflowRun, Template]

    types = with_config_value :isa_json_compliance_enabled, true do
      Seek::Util.searchable_types
    end

    # first as strings for more readable failed assertion message
    assert_equal expected.map(&:to_s).sort, types.map(&:to_s).sort

    # double check they are actual types
    assert_equal expected.sort_by(&:to_s), types.sort_by(&:to_s)

    with_config_value :events_enabled, false do
      with_config_value :isa_json_compliance_enabled, true do
        Seek::Util.clear_cached
        types = Seek::Util.searchable_types
        assert_equal (expected - [Event]).map(&:to_s).sort, types.map(&:to_s).sort
      end
    end

    with_config_value :programmes_enabled, false do
      with_config_value :isa_json_compliance_enabled, true do
        Seek::Util.clear_cached
        types = Seek::Util.searchable_types
        assert_equal (expected - [Programme]).map(&:to_s).sort, types.map(&:to_s).sort
      end
    end

    with_config_value :isa_json_compliance_enabled, false do
      types = Seek::Util.searchable_types
      assert_equal (expected - [Template]).map(&:to_s).sort, types.map(&:to_s).sort
    end

  end

  test 'multi-file assets' do
    expected = [Model]
    types = Seek::Util.multi_files_asset_types
    # first as strings for more readable failed assertion message
    assert_equal expected.map(&:to_s).sort, types.map(&:to_s).sort

    # double check they are actual types
    assert_equal expected.sort_by(&:to_s), types.sort_by(&:to_s)
    expected.each do |type|
      assert Seek::Util.is_multi_file_asset_type?(type)
    end
  end

  test 'doiable asset types' do
    types = Seek::Util.doiable_asset_types

    expected = [DataFile, Document, FileTemplate, Model, Presentation, Sop, Investigation, Study, Assay, Workflow]

    # first as strings for more readable failed assertion message
    assert_equal expected.map(&:to_s).sort, types.map(&:to_s).sort

    # double check they are actual types
    assert_equal expected.sort_by(&:to_s), types.sort_by(&:to_s)
  end

  test 'filter out if disabled' do
    with_config_value :workflows_enabled, true do
      with_config_value :events_enabled, true do
        with_config_value :programmes_enabled, true do
          with_config_value :samples_enabled, true do
            with_config_value :publications_enabled, true do

              Seek::Util.clear_cached

              assert Seek::Util.persistent_classes.include?(Workflow)
              assert Seek::Util.authorized_types.include?(Workflow)
              assert Seek::Util.asset_types.include?(Workflow)
              assert Seek::Util.user_creatable_types.include?(Workflow)
              assert Seek::Util.searchable_types.include?(Workflow)
              assert Seek::Util.lookup_class('Workflow', raise: false)

              assert Seek::Util.persistent_classes.include?(Event)
              assert Seek::Util.authorized_types.include?(Event)
              assert Seek::Util.user_creatable_types.include?(Event)
              assert Seek::Util.searchable_types.include?(Event)
              assert Seek::Util.lookup_class('Event', raise: false)

              assert Seek::Util.persistent_classes.include?(Sample)
              assert Seek::Util.authorized_types.include?(Sample)
              assert Seek::Util.asset_types.include?(Sample)
              assert Seek::Util.user_creatable_types.include?(Sample)
              assert Seek::Util.searchable_types.include?(Sample)
              assert Seek::Util.lookup_class('Sample', raise: false)

              assert Seek::Util.persistent_classes.include?(Programme)
              assert Seek::Util.searchable_types.include?(Programme)
              assert Seek::Util.lookup_class('Programme', raise: false)

              assert Seek::Util.persistent_classes.include?(Publication)
              assert Seek::Util.authorized_types.include?(Publication)
              assert Seek::Util.asset_types.include?(Publication)
              assert Seek::Util.user_creatable_types.include?(Publication)
              assert Seek::Util.searchable_types.include?(Publication)
              assert Seek::Util.lookup_class('Publication', raise: false)

              with_config_value :workflows_enabled, false do
                Seek::Util.clear_cached
                refute Seek::Util.persistent_classes.include?(Workflow)
                refute Seek::Util.authorized_types.include?(Workflow)
                refute Seek::Util.asset_types.include?(Workflow)
                refute Seek::Util.user_creatable_types.include?(Workflow)
                refute Seek::Util.searchable_types.include?(Workflow)
                assert_nil Seek::Util.lookup_class('Workflow', raise: false)
              end

              with_config_value :events_enabled, false do
                Seek::Util.clear_cached
                refute Seek::Util.persistent_classes.include?(Event)
                refute Seek::Util.authorized_types.include?(Event)
                refute Seek::Util.user_creatable_types.include?(Event)
                refute Seek::Util.searchable_types.include?(Event)
                assert_nil Seek::Util.lookup_class('Event', raise: false)
              end

              with_config_value :samples_enabled, false do
                Seek::Util.clear_cached
                refute Seek::Util.persistent_classes.include?(Sample)
                refute Seek::Util.authorized_types.include?(Sample)
                refute Seek::Util.asset_types.include?(Sample)
                refute Seek::Util.user_creatable_types.include?(Sample)
                refute Seek::Util.searchable_types.include?(Sample)
                assert_nil Seek::Util.lookup_class('Sample', raise: false)
              end

              with_config_value :programmes_enabled, false do
                Seek::Util.clear_cached
                refute Seek::Util.persistent_classes.include?(Programme)
                refute Seek::Util.searchable_types.include?(Programme)
                assert_nil Seek::Util.lookup_class('Programme', raise: false)
              end

              with_config_value :publications_enabled, false do
                Seek::Util.clear_cached
                refute Seek::Util.persistent_classes.include?(Publication)
                refute Seek::Util.authorized_types.include?(Publication)
                refute Seek::Util.asset_types.include?(Publication)
                refute Seek::Util.user_creatable_types.include?(Publication)
                refute Seek::Util.searchable_types.include?(Publication)
                assert_nil Seek::Util.lookup_class('Publication', raise: false)
              end

            end
          end
        end
      end
    end
  end

  test 'lookup_class' do
    assert Seek::Util.lookup_class('Publication', raise: false)
    assert Seek::Util.lookup_class('Workflow', raise: false)
    assert_nil Seek::Util.lookup_class('String', raise: false)
    assert_nil Seek::Util.lookup_class('WorkflowInternals::Structure', raise: false)
    assert_nil Seek::Util.lookup_class('gdfghdfhdfhdfhdfhdfh', raise: false)
    exception = assert_raises(NameError) do
      Seek::Util.lookup_class('String')
    end
    assert_includes exception.message, 'not an appropriate class'
  end

  test 'extended_metadata_supported_types returns correct models' do
    supported_types = Seek::Util.extended_metadata_supported_types.map(&:name)
    expected_types = %w[Assay Collection DataFile Document Event ExtendedMetadata Investigation Model ObservationUnit Presentation Project Sop Study]
    assert_equal expected_types.sort, supported_types.sort
  end

  test 'schema org supported types' do
    expected = %w[AssetsCreator Collection DataFile Document Event HumanDisease Institution Organism Person Presentation Programme Project Publication Sample Sop Workflow]
    assert_equal expected, Seek::Util.schema_org_supported_types.map(&:name)
  end

  test 'live_job_workers only counts workers with a recent heartbeat' do
    create_solid_queue_process('worker-1', kind: 'Worker')
    create_solid_queue_process('worker-stale', kind: 'Worker', alive: false)
    create_solid_queue_process('dispatcher-1', kind: 'Dispatcher')

    assert_equal ['worker-1'], Seek::Util.live_job_workers.pluck(:name)
  end

  test 'configured_queue_names reads the queues from the worker configuration' do
    names = Seek::Util.configured_queue_names

    assert_equal names.uniq.sort, names
    assert_includes names, QueueNames::DEFAULT
    assert_includes names, 'solid_queue_recurring'
    assert_not_includes names, '*'
  end

  test 'active_queue_names lists the queues live workers are serving' do
    create_solid_queue_process('worker-1', queues: 'indexing')
    create_solid_queue_process('worker-2', queues: 'authlookup, indexing')
    create_solid_queue_process('worker-stale', queues: 'samples', alive: false)

    assert_equal %w[authlookup indexing], Seek::Util.active_queue_names
  end

  test 'solid_queue_supervisor_pid returns nil when the pidfile is missing' do
    SolidQueue.stub(:supervisor_pidfile, '/no/such/pidfile') do
      assert_nil Seek::Util.solid_queue_supervisor_pid
    end
  end

  test 'solid_queue_supervisor_pid interprets the running process' do
    Tempfile.create('supervisor.pid') do |file|
      file.write("12345\n")
      file.rewind
      SolidQueue.stub(:supervisor_pidfile, file.path) do
        # Live process - signal 0 succeeds
        Process.stub(:kill, 1) do
          assert_equal 12_345, Seek::Util.solid_queue_supervisor_pid
        end

        # Stale pidfile - no such process
        Process.stub(:kill, ->(*) { raise Errno::ESRCH }) do
          assert_nil Seek::Util.solid_queue_supervisor_pid
        end

        # Process exists but owned by another user - still running
        Process.stub(:kill, ->(*) { raise Errno::EPERM }) do
          assert_equal 12_345, Seek::Util.solid_queue_supervisor_pid
        end
      end
    end
  end

  private

  def create_solid_queue_process(name, kind: 'Worker', queues: nil, alive: true)
    heartbeat = alive ? Time.current : (SolidQueue.process_alive_threshold * 2).ago
    attributes = { name: name, kind: kind, pid: SolidQueue::Process.count + 1, hostname: 'test',
                   supervisor_id: nil, metadata: queues ? { 'queues' => queues } : {},
                   last_heartbeat_at: heartbeat }
    SolidQueue::Process.create!(attributes)
  end

end
