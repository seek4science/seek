require 'test_helper'
require 'libxml'

class RDFGenerationTest < ActiveSupport::TestCase
  include Rightfield::Rightfield

  test 'rightfield rdf generation' do
    df = FactoryBot.create :rightfield_annotated_datafile
    refute_nil(df.content_blob)
    rdf = generate_rightfield_rdf(df)
    refute_nil(rdf)

    # just checks it is valid rdf/xml and contains some statements for now
    RDF::Reader.for(:rdfxml).new(rdf) do |reader|
      assert_equal 2, reader.statements.count
      assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), reader.statements.first.subject
    end
  end

  test 'rdf storage path' do
    public = FactoryBot.create(:assay, policy: FactoryBot.create(:public_policy))
    assert_equal File.join(Rails.root, 'tmp/testing-filestore/rdf/public', "Assay-test-#{public.id}.rdf"), public.rdf_storage_path

    private = FactoryBot.create(:assay, policy: FactoryBot.create(:private_policy))
    assert_equal File.join(Rails.root, 'tmp/testing-filestore/rdf/private', "Assay-test-#{private.id}.rdf"), private.rdf_storage_path
  end

  test 'save rdf file' do
    assay = FactoryBot.create(:assay, policy: FactoryBot.create(:public_policy))
    assert assay.can_view?(nil)

    expected_rdf_file = File.join(Rails.root, 'tmp/testing-filestore/rdf/public', "Assay-test-#{assay.id}.rdf")
    FileUtils.rm expected_rdf_file if File.exist?(expected_rdf_file)

    assay.save_rdf_file

    assert File.exist?(expected_rdf_file)
    rdf = ''
    open(expected_rdf_file) do |f|
      rdf = f.read
    end
    assert_equal assay.to_rdf, rdf
    FileUtils.rm expected_rdf_file
    assert !File.exist?(expected_rdf_file)
  end

  test 'rdf with problem excel file' do
    # a file that was found to cause an error during the RightField part of the RDF generation.
    df = FactoryBot.create(:data_file, content_blob: FactoryBot.create(:spreadsheet_content_blob, data: File.new("#{Rails.root}/test/fixtures/files/test_file_FakStudied_OK.xls", 'rb').read))
    rdf = df.to_rdf
    refute_nil rdf

    # just checks it is valid and contains some statements
    graph = RDF::Graph.new do |graph|
      RDF::Reader.for(:ttl).new(rdf) {|reader| graph << reader}
    end
    assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), graph.statements.first.subject
  end

  test 'save private rdf' do
    sop = FactoryBot.create(:sop, policy: FactoryBot.create(:private_policy))
    assert !sop.can_view?(nil)

    expected_rdf_file = File.join(Rails.root, 'tmp/testing-filestore/rdf/private', "Sop-test-#{sop.id}.rdf")
    FileUtils.rm expected_rdf_file if File.exist?(expected_rdf_file)

    sop.save_rdf_file

    assert File.exist?(expected_rdf_file)
    rdf = ''
    open(expected_rdf_file) do |f|
      rdf = f.read
    end
    assert_equal sop.to_rdf, rdf
    FileUtils.rm expected_rdf_file
    assert !File.exist?(expected_rdf_file)
  end

  test 'rdf moves from public to private when permissions change' do
    User.with_current_user FactoryBot.create(:user) do
      assay = FactoryBot.create(:assay, policy: FactoryBot.create(:public_policy))
      assert assay.can_view?(nil)

      public_rdf_file = File.join(Rails.root, 'tmp/testing-filestore/rdf/public', "Assay-test-#{assay.id}.rdf")
      private_rdf_file = File.join(Rails.root, 'tmp/testing-filestore/rdf/private', "Assay-test-#{assay.id}.rdf")
      FileUtils.rm public_rdf_file if File.exist?(public_rdf_file)
      FileUtils.rm private_rdf_file if File.exist?(private_rdf_file)

      file = assay.save_rdf_file
      assert_equal public_rdf_file, file

      assert File.exist?(public_rdf_file)
      assert !File.exist?(private_rdf_file)

      assay.policy = FactoryBot.create(:private_policy)
      disable_authorization_checks do
        assay.save!
      end

      assert !assay.can_view?(nil)
      file = assay.save_rdf_file
      assert_equal private_rdf_file, file

      assert File.exist?(private_rdf_file)
      assert !File.exist?(public_rdf_file)

      assay.policy = FactoryBot.create(:public_policy)
      disable_authorization_checks do
        assay.save!
      end

      assert assay.can_view?(nil)
      file = assay.save_rdf_file
      assert_equal public_rdf_file, file

      assert File.exist?(public_rdf_file)
      assert !File.exist?(private_rdf_file)
    end
  end

  test 'rightfield rdf graph generation' do
    df = FactoryBot.create :rightfield_annotated_datafile
    rdf = generate_rightfield_rdf_graph(df)
    assert_not_nil rdf
    assert rdf.is_a?(RDF::Graph)
    assert_equal 2, rdf.statements.count
    assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), rdf.statements.first.subject
  end

  test 'datafile to_rdf' do
    df = FactoryBot.create :rightfield_annotated_datafile
    rdf = df.to_rdf
    assert_not_nil rdf
    # just checks it is valid rdf/xml and contains some statements for now
    graph = RDF::Graph.new do |graph|
      RDF::Reader.for(:ttl).new(rdf) {|reader| graph << reader}
    end

    assert graph.statements.count > 0
    assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), graph.statements.first.subject

  end

  test 'non spreadsheet datafile to_rdf' do
    df = FactoryBot.create :non_spreadsheet_datafile
    rdf = df.to_rdf
    assert_not_nil rdf

    graph = RDF::Graph.new do |graph|
      RDF::Reader.for(:ttl).new(rdf) {|reader| graph << reader}
    end
    assert graph.statements.count > 0
    assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), graph.statements.first.subject

  end

  test 'xlsx datafile to_rdf' do
    df = FactoryBot.create :xlsx_spreadsheet_datafile

    rdf = df.to_rdf
    assert_not_nil rdf

    graph = RDF::Graph.new do |graph|
      RDF::Reader.for(:ttl).new(rdf) {|reader| graph << reader}
    end
    assert graph.statements.count > 0
    assert_equal RDF::URI.new("http://localhost:3000/data_files/#{df.id}"), graph.statements.first.subject

  end

  test 'rdf type uri' do
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Data'), FactoryBot.create(:data_file).rdf_type_uri
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Model'), FactoryBot.create(:model).rdf_type_uri
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#SOP'), FactoryBot.create(:sop).rdf_type_uri
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Experimental_assay'), FactoryBot.create(:experimental_assay).rdf_type_uri
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Modelling_analysis'), FactoryBot.create(:modelling_assay).rdf_type_uri
    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Organism'), FactoryBot.create(:organism).rdf_type_uri


    assert_equal RDF::URI.new('http://jermontology.org/ontology/JERMOntology#Simulation_data'), FactoryBot.create(:data_file,simulation_data:true).rdf_type_uri

  end

  test 'rdf_seek_id' do
    df = FactoryBot.create(:data_file)
    assert_equal "http://localhost:3000/data_files/#{df.id}",df.rdf_seek_id
  end

  test 'rdf_supported?' do
    assert FactoryBot.create(:person).rdf_supported?
    assert FactoryBot.create(:data_file).rdf_supported?
    assert FactoryBot.create(:event).rdf_supported?
    assert FactoryBot.create(:institution).rdf_supported?
    assert FactoryBot.create(:document).rdf_supported?

    # supported by the Schema.org description, but don't generate RDF
    refute FactoryBot.create(:assets_creator).rdf_supported?

    # no Schema.org description
    refute FactoryBot.create(:assay).rdf_supported?
    refute FactoryBot.create(:study).rdf_supported?
    refute FactoryBot.create(:model).rdf_supported?
  end

  test 'workflow rdf uses the same schema.org and bioschemas terms for the bioschemas and ro-crate statements' do
    workflow = FactoryBot.create(:workflow)
    graph = parse_rdf(workflow.to_rdf)

    terms = graph.statements.flat_map(&:to_triple).select(&:uri?).map(&:to_s)
    assert_empty terms.select { |t| t.start_with?('http://schema.org/') }

    crate = RDF::URI("#{workflow.rdf_seek_id}/crate/")
    assert graph.has_statement?(RDF::Statement(crate, RDF.type, RDF::URI('https://schema.org/Dataset')))
    assert graph.has_statement?(RDF::Statement(workflow.rdf_resource, RDF::URI('https://schema.org/name'),
                                               RDF::Literal('This Workflow')))
    main_file = RDF::URI("#{workflow.rdf_seek_id}/crate/workflow.cwl")
    assert graph.has_statement?(RDF::Statement(main_file, RDF::URI('https://schema.org/name'),
                                               RDF::Literal('This Workflow')))

    computational_workflow = RDF::URI('https://bioschemas.org/terms/ComputationalWorkflow')
    assert_equal [workflow.rdf_resource, main_file].map(&:to_s).sort,
                 graph.query([nil, RDF.type, computational_workflow]).map { |s| s.subject.to_s }.sort
  end

  test 'workflow rdf includes the programming language, inputs and outputs from the bioschemas json-ld' do
    workflow = FactoryBot.create(:cwl_packed_workflow)
    workflow.internals = workflow.extractor.metadata[:internals]
    disable_authorization_checks { workflow.save! }
    refute_empty workflow.inputs
    refute_empty workflow.outputs
    graph = parse_rdf(workflow.to_rdf)

    language = RDF::URI("#{workflow.rdf_seek_id}#cwl")
    assert graph.has_statement?(RDF::Statement(workflow.rdf_resource, RDF::URI('https://schema.org/programmingLanguage'),
                                               language))
    assert graph.has_statement?(RDF::Statement(language, RDF::URI('https://schema.org/name'),
                                               RDF::Literal('Common Workflow Language')))

    formal_parameter = RDF::URI('https://bioschemas.org/terms/FormalParameter')
    { 'https://bioschemas.org/terms/input' => workflow.inputs,
      'https://bioschemas.org/terms/output' => workflow.outputs }.each do |property, parameters|
      values = graph.query([workflow.rdf_resource, RDF::URI(property), nil]).map(&:object)
      assert_equal parameters.count, values.count
      values.each do |parameter|
        assert parameter.uri?
        assert parameter.to_s.start_with?("#{workflow.rdf_seek_id}#")
        assert graph.has_statement?(RDF::Statement(parameter, RDF.type, formal_parameter))
      end
    end
  end

  test 'workflow rdf includes topics and disciplines as about and operations as featureList' do
    FactoryBot.create(:topics_controlled_vocab)
    FactoryBot.create(:operations_controlled_vocab)
    FactoryBot.create(:disciplines_controlled_vocab)
    person = FactoryBot.create(:person)
    workflow = FactoryBot.create(:workflow, contributor: person)
    User.with_current_user(person.user) do
      workflow.topic_annotations = 'Chemistry'
      workflow.operation_annotations = 'Clustering'
      workflow.discipline_annotations = 'Physics and Astronomy'
      disable_authorization_checks { workflow.save! }
    end

    graph = parse_rdf(workflow.reload.to_rdf)
    main_file = RDF::URI("#{workflow.rdf_seek_id}/crate/workflow.cwl")
    topic = RDF::URI('http://edamontology.org/topic_3314')
    discipline = RDF::URI('https://openalex.org/fields/31')
    operation = RDF::URI('http://edamontology.org/operation_3432')
    [workflow.rdf_resource, main_file].each do |subject|
      assert graph.has_statement?(RDF::Statement(subject, RDF::URI('https://schema.org/about'), topic))
      assert graph.has_statement?(RDF::Statement(subject, RDF::URI('https://schema.org/about'), discipline))
      assert graph.has_statement?(RDF::Statement(subject, RDF::URI('https://schema.org/featureList'), operation))
    end
    in_set = RDF::URI('https://schema.org/inDefinedTermSet')
    assert graph.has_statement?(RDF::Statement(discipline, in_set, RDF::URI('https://openalex.org/fields')))
    assert graph.has_statement?(RDF::Statement(topic, in_set, RDF::URI('http://edamontology.org')))
    assert graph.has_statement?(RDF::Statement(topic, RDF.type, RDF::URI('https://schema.org/DefinedTerm')))
    assert graph.has_statement?(RDF::Statement(topic, RDF::URI('https://schema.org/name'), RDF::Literal('Chemistry')))
    assert graph.has_statement?(RDF::Statement(operation, RDF::URI('https://schema.org/name'),
                                               RDF::Literal('Clustering')))
  end

  test 'ro-crate json-ld contexts are preloaded and not fetched' do
    Seek::Rdf::JSONLdContexts::CONTEXTS.select { |url, _| url.start_with?('https://w3id.org/ro/crate/') }.each do |url, filename|
      document = JSON.parse(File.read(File.join(Seek::Rdf::JSONLdContexts::DIRECTORY, filename)))
      assert_equal url, document['@id']

      # WebMock blocks any remote request, so this fails if the context would be fetched
      json = { '@context' => url, '@id' => 'http://example.com/crate/', '@type' => 'Dataset', 'name' => 'A crate' }
      statements = RDF::Reader.for(:jsonld).new(json.to_json).statements
      assert_includes statements.map { |st| [st.predicate.to_s, st.object.to_s] }, ['http://schema.org/name', 'A crate']
      assert_includes statements.map { |st| [st.predicate.to_s, st.object.to_s] },
                      [RDF.type.to_s, 'http://schema.org/Dataset']
    end
  end

  test 'workflow run crate json-ld context is preloaded and not fetched' do
    # WebMock blocks any remote request, so this fails if the context would be fetched
    json = { '@context' => ['https://w3id.org/ro/crate/1.1/context', 'https://w3id.org/ro/terms/workflow-run/context'],
             '@id' => 'http://example.com/crate/image', '@type' => 'ContainerImage', 'tag' => 'latest' }
    statements = RDF::Reader.for(:jsonld).new(json.to_json).statements.map { |st| [st.predicate.to_s, st.object.to_s] }
    assert_includes statements, [RDF.type.to_s, 'https://w3id.org/ro/terms/workflow-run#ContainerImage']
    assert_includes statements, ['https://w3id.org/ro/terms/workflow-run#tag', 'latest']
  end

  test 'workflow run rdf comes from its crate' do
    workflow = FactoryBot.create(:public_workflow)
    run = FactoryBot.create(:public_workflow_run, workflow: workflow)
    assert run.rdf_supported?
    refute run.schema_org_supported?

    graph = parse_rdf(run.to_rdf)
    schema = RDF::Vocabulary.new('https://schema.org/')
    crate = RDF::URI("#{run.rdf_seek_id}/crate/")
    action = RDF::URI("#{run.rdf_seek_id}/crate/#run-1")

    assert graph.has_statement?(RDF::Statement(run.rdf_resource, schema.subjectOf, crate))
    assert_equal run.projects.map(&:rdf_seek_id),
                 graph.query([run.rdf_resource, schema.producer, nil]).map { |st| st.object.to_s }
    assert graph.has_statement?(RDF::Statement(run.rdf_resource, schema.instrument, workflow.rdf_resource))
    assert graph.has_statement?(RDF::Statement(run.rdf_resource, schema.instrument,
                                               RDF::URI("#{workflow.rdf_seek_id}?version=1")))

    assert graph.has_statement?(RDF::Statement(crate, RDF.type, schema.Dataset))
    assert graph.has_statement?(RDF::Statement(crate, schema.name, RDF::Literal('Run of Sort lines on input.txt')))
    assert graph.has_statement?(RDF::Statement(crate, schema.mentions, action))
    assert graph.has_statement?(RDF::Statement(action, RDF.type, schema.CreateAction))
    assert graph.has_statement?(RDF::Statement(action, schema.instrument,
                                               RDF::URI("#{run.rdf_seek_id}/crate/packed.cwl")))
    assert graph.has_statement?(RDF::Statement(action, schema.object, RDF::URI('https://example.com/data/input.txt')))
    assert graph.has_statement?(RDF::Statement(action, schema.result, RDF::URI('https://example.com/data/output.txt')))
    assert graph.has_statement?(RDF::Statement(action, schema.agent,
                                               RDF::URI('https://orcid.org/0000-0002-1825-0097')))

    terms = graph.statements.flat_map(&:to_triple).select(&:uri?).map(&:to_s)
    assert_empty terms.select { |t| t.start_with?('http://schema.org/') }

    # no Schema.org description of the run itself
    assert_empty graph.query([run.rdf_resource, RDF.type, nil]).to_a
    assert_empty graph.query([run.rdf_resource, schema.name, nil]).to_a
  end

  test "workflow run rdf doesn't name a workflow that isn't public" do
    workflow = FactoryBot.create(:workflow, policy: FactoryBot.create(:private_policy))
    run = FactoryBot.create(:public_workflow_run, workflow: workflow)

    graph = parse_rdf(run.to_rdf)
    schema = RDF::Vocabulary.new('https://schema.org/')
    assert graph.has_statement?(RDF::Statement(run.rdf_resource, schema.subjectOf, RDF::URI("#{run.rdf_seek_id}/crate/")))
    assert_empty graph.query([run.rdf_resource, schema.instrument, nil]).to_a
    refute(graph.statements.any? { |st| st.object.to_s.start_with?(workflow.rdf_seek_id) })
  end

  test "workflow run rdf says its public DataFiles are the same as the crate's files" do
    run = FactoryBot.create(:public_workflow_run)
    run.register_data_files
    input = run.input_data_files.first
    output = run.output_data_files.first
    disable_authorization_checks { output.update!(policy: FactoryBot.create(:private_policy)) }

    graph = parse_rdf(WorkflowRun.find(run.id).to_rdf)
    same_as = RDF::URI('https://schema.org/sameAs')
    assert graph.has_statement?(RDF::Statement(input.rdf_resource, same_as, RDF::URI('https://example.com/data/input.txt')))
    assert_empty graph.query([output.rdf_resource, nil, nil]).to_a
  end

  test "workflow run rdf says DataFiles from files in the crate are the same as the files' IRIs in the crate" do
    run = FactoryBot.create(:public_workflow_run, content_blob: FactoryBot.build(:nextflow_run_crate))
    run.register_data_files
    data_file = run.output_data_files.detect { |df| df.title == 'sample1.fastp.json' }

    graph = parse_rdf(WorkflowRun.find(run.id).to_rdf)
    file = RDF::URI("#{run.rdf_seek_id}/crate/results/fastp/sample1.fastp.json")
    assert graph.has_statement?(RDF::Statement(data_file.rdf_resource, RDF::URI('https://schema.org/sameAs'), file))
    # the IRI is the one the crate's own statements are about
    assert graph.has_statement?(RDF::Statement(file, RDF::URI('https://schema.org/name'),
                                               RDF::Literal('sample1.fastp.json')))
  end

  test 'workflow run rdf without a workflow' do
    run = FactoryBot.create(:public_workflow_run, workflow: nil)

    graph = parse_rdf(run.to_rdf)
    schema = RDF::Vocabulary.new('https://schema.org/')
    assert graph.has_statement?(RDF::Statement(run.rdf_resource, schema.subjectOf, RDF::URI("#{run.rdf_seek_id}/crate/")))
    assert_empty graph.query([run.rdf_resource, schema.instrument, nil]).to_a
  end

  test "workflow run rdf is empty if its crate can't be read" do
    run = FactoryBot.create(:public_workflow_run)
    File.delete(run.content_blob.filepath)
    run = WorkflowRun.find(run.id)

    assert_nil run.ro_crate_metadata
    assert_empty parse_rdf(run.to_rdf).statements.to_a
  end

  # ---------------------------------------------------------------------------
  # Nested extended metadata
  # ---------------------------------------------------------------------------

  test 'linked extended metadata single emits blank node with nested triples' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_single_nested_emt))
    em.set_attribute_value('retention_period', { 'start_date' => '2020-01-01', 'end_date' => '2030-12-31' })
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    outer = graph.query([sub, RDF::URI('http://example.org/retentionPeriod'), nil]).to_a
    assert_equal 1, outer.size, 'Expected one retentionPeriod triple'
    blank = outer.first.object
    assert blank.node?, "Expected a blank node for retentionPeriod, got: #{blank.inspect}"
    starts = graph.query([blank, RDF::URI('http://example.org/startDate'), nil]).map { |s| s.object.to_s }
    assert_equal ['2020-01-01'], starts
    ends = graph.query([blank, RDF::URI('http://example.org/endDate'), nil]).map { |s| s.object.to_s }
    assert_equal ['2030-12-31'], ends
  end

  test 'linked extended metadata multi emits one blank node per item' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_multi_nested_emt))
    contacts = [{ 'name' => 'Alice', 'email' => 'alice@example.org' },
                { 'name' => 'Bob', 'email' => 'bob@example.org' }]
    em.set_attribute_value('contact_points', contacts)
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    blanks = graph.query([sub, RDF::URI('http://example.org/contactPoint'), nil]).map(&:object)
    assert_equal 2, blanks.size, 'Expected two contactPoint blank nodes'
    blanks.each { |b| assert b.node?, "Expected blank node, got: #{b.inspect}" }
    names = blanks.flat_map { |b| graph.query([b, RDF::URI('http://xmlns.com/foaf/0.1/name'), nil]).map { |s| s.object.to_s } }
    assert_equal %w[Alice Bob].sort, names.sort
  end

  test 'nested attribute without pid is silently skipped in rdf export' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_partial_pid_emt))
    em.set_attribute_value('period', { 'start_date' => '2020-01-01', 'end_date' => '2030-12-31' })
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    blank = graph.query([sub, RDF::URI('http://example.org/period'), nil]).first.object
    assert_equal 1, graph.query([blank, RDF::URI('http://example.org/startDate'), nil]).to_a.size
    assert_empty graph.query([blank, RDF::URI('http://example.org/endDate'), nil]).to_a,
                 'end_date (no pid) must not appear in RDF'
  end

  test 'flat extended metadata attribute still emits plain literal triple' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_flat_emt))
    em.set_attribute_value('population', 'adults only')
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    objects = graph.query([sub, RDF::URI('http://example.org/population'), nil]).map(&:object)
    assert_equal 1, objects.size
    assert objects.first.literal?, 'Expected a plain literal, not a blank node'
    assert_equal 'adults only', objects.first.to_s
  end

  test 'extended metadata attributes emit correctly typed XSD literals for all scalar base types' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_all_types_emt))
    em.set_attribute_value('str_field', 'hello')
    em.set_attribute_value('text_field', 'some long text')
    em.set_attribute_value('int_field', 42)
    em.set_attribute_value('float_field', 3.14)
    em.set_attribute_value('bool_field', true)
    em.set_attribute_value('date_field', '2024-06-01')
    em.set_attribute_value('datetime_field', '2024-06-01T12:00:00')
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    str = graph.query([sub, RDF::URI('http://example.org/strField'), nil]).first&.object
    assert str&.literal?, 'String must emit a literal'
    assert_equal 'hello', str.to_s

    text = graph.query([sub, RDF::URI('http://example.org/textField'), nil]).first&.object
    assert text&.literal?, 'Text must emit a literal'
    assert_equal 'some long text', text.to_s

    int = graph.query([sub, RDF::URI('http://example.org/intField'), nil]).first&.object
    assert_equal RDF::XSD.integer.to_s, int.datatype.to_s, 'Integer must carry xsd:integer'
    assert_equal '42', int.to_s

    float = graph.query([sub, RDF::URI('http://example.org/floatField'), nil]).first&.object
    assert_equal RDF::XSD.double.to_s, float.datatype.to_s, 'Float must carry xsd:double'

    bool = graph.query([sub, RDF::URI('http://example.org/boolField'), nil]).first&.object
    assert_equal RDF::XSD.boolean.to_s, bool.datatype.to_s, 'Boolean must carry xsd:boolean'
    assert_equal 'true', bool.to_s

    date = graph.query([sub, RDF::URI('http://example.org/dateField'), nil]).first&.object
    assert_equal RDF::XSD.date.to_s, date.datatype.to_s, 'Date must carry xsd:date'
    assert_equal '2024-06-01', date.to_s

    dt = graph.query([sub, RDF::URI('http://example.org/datetimeField'), nil]).first&.object
    assert_equal RDF::XSD.dateTime.to_s, dt.datatype.to_s, 'DateTime must carry xsd:dateTime'
    # The lexical may carry a normalized timezone offset (e.g. "+00:00") added by DateTime parsing.
    assert_match(/\A2024-06-01T12:00:00(\+\d\d:\d\d|Z)?\z/, dt.to_s)
  end

  test 'date attributes stored in non-XSD lexical formats are normalized when exported' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_date_emt))
    em.set_attribute_value('start_date', '2 Feb 2015')
    em.set_attribute_value('created_at', 'Thu, 11 Feb 2016 15:39:55 +0000')
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    date = graph.query([sub, RDF::URI('http://example.org/startDate'), nil]).first&.object
    assert_equal RDF::XSD.date.to_s, date.datatype.to_s
    assert_equal '2015-02-02', date.to_s

    dt = graph.query([sub, RDF::URI('http://example.org/createdAt'), nil]).first&.object
    assert_equal RDF::XSD.dateTime.to_s, dt.datatype.to_s
    assert_match(/\A2016-02-11T15:39:55/, dt.to_s)
  end

  test 'blank scalar extended metadata values are skipped in rdf export' do
    skip 'extended metadata is left out of the Schema.org RDF'

    em = ExtendedMetadata.new(extended_metadata_type: FactoryBot.create(:rdf_test_data_file_all_types_emt))
    em.set_attribute_value('str_field', 'present')
    em.set_attribute_value('int_field', '')
    em.set_attribute_value('float_field', '')
    em.set_attribute_value('bool_field', '')
    em.set_attribute_value('date_field', '')
    em.set_attribute_value('datetime_field', '')
    df = FactoryBot.create(:data_file, extended_metadata: em)
    graph = parse_rdf(df.to_rdf)
    sub = RDF::URI(df.rdf_resource.to_s)

    assert_equal 1, graph.query([sub, RDF::URI('http://example.org/strField'), nil]).to_a.size,
                 'non-blank string should still be emitted'
    %w[intField floatField boolField dateField datetimeField].each do |fragment|
      assert_empty graph.query([sub, RDF::URI("http://example.org/#{fragment}"), nil]).to_a,
                   "blank #{fragment} value must not be emitted"
    end
  end

  private

  def parse_rdf(ttl)
    RDF::Graph.new { |g| RDF::Reader.for(:ttl).new(ttl) { |r| g << r } }
  end
end
