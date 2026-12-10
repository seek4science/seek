require 'test_helper'
require 'triple_store_test_helper'

class SparqlQueriesTest < ActionDispatch::IntegrationTest
  include TripleStoreTestHelper

  QUERIES = YAML.load_file(Rails.root.join('config', 'sparql_queries.yml')).freeze

  def setup
    @repository = Seek::Rdf::RdfRepository.instance
    skip('these tests need a configured triple store') unless @repository.configured?

    # start from an empty store, so that leftovers from elsewhere can't mask a missing triple
    clear_triple_store(@repository)

    @person = FactoryBot.create(:person)
    @project = @person.projects.first
    @programme = @project.programme
    @institution = @person.institutions.first

    User.current_user = @person.user

    @investigation = FactoryBot.create(:investigation, projects: [@project], contributor: @person,
                                                       policy: FactoryBot.create(:public_policy))
    @study = FactoryBot.create(:study, investigation: @investigation, contributor: @person,
                                       policy: FactoryBot.create(:public_policy))
    @assay = FactoryBot.create(:experimental_assay, study: @study, contributor: @person,
                                                    policy: FactoryBot.create(:public_policy))
    # creators (not just contributor) are needed for the jerm:isCreatorOf triples
    @data_file = FactoryBot.create(:data_file, projects: [@project], contributor: @person,
                                               creators: [@person], policy: FactoryBot.create(:public_policy))
    @model = FactoryBot.create(:model, projects: [@project], contributor: @person,
                                       creators: [@person], policy: FactoryBot.create(:public_policy))
    @sop = FactoryBot.create(:sop, projects: [@project], contributor: @person,
                                   creators: [@person], policy: FactoryBot.create(:public_policy))
    # publication creators are derived from its authors, so can't be set directly here
    @publication = FactoryBot.create(:publication, projects: [@project], contributor: @person,
                                                   journal: 'Journal of Things', published_date: '2017-10-10',
                                                   doi: '10.5072/abcd',
                                                   publication_authors: [
                                                     FactoryBot.build(:publication_author, person: @person,
                                                                                           first_name: @person.first_name,
                                                                                           last_name: @person.last_name)
                                                   ],
                                                   policy: FactoryBot.create(:public_policy))
    @sample_type = FactoryBot.create(:simple_sample_type, projects: [@project], contributor: @person)
    @sample = FactoryBot.create(:sample, sample_type: @sample_type, projects: [@project],
                                         contributor: @person, policy: FactoryBot.create(:public_policy))
    @organism = FactoryBot.create(:organism)
    @strain = FactoryBot.create(:strain, organism: @organism, projects: [@project],
                                         policy: FactoryBot.create(:public_policy))
    @workflow = FactoryBot.create(:workflow, projects: [@project], contributor: @person,
                                             creators: [@person], policy: FactoryBot.create(:public_policy))
    FactoryBot.create(:topics_controlled_vocab)
    FactoryBot.create(:operations_controlled_vocab)
    disciplines = FactoryBot.create(:disciplines_controlled_vocab)
    disciplines.sample_controlled_vocab_terms.create!(label: 'Computer Science', iri: 'https://openalex.org/fields/17',
                                                      parent_iri: 'https://openalex.org/domains/3')
    @workflow.topic_annotations = 'Chemistry'
    @workflow.operation_annotations = 'Clustering, Correlation'
    @workflow.discipline_annotations = 'Physics and Astronomy, Computer Science'
    disable_authorization_checks { @workflow.save! }
    @workflow_run = FactoryBot.create(:workflow_run, workflow: @workflow, projects: [@project], contributor: @person,
                                                     policy: FactoryBot.create(:public_policy))

    rdf_items.each { |item| @repository.send_rdf(item) if item.rdf_supported? }
  end

  def teardown
    return unless @repository&.configured?

    clear_triple_store(@repository)
    rdf_items.each { |item| item.delete_rdf_file if item.rdf_supported? }
  end

  def rdf_items
    [@investigation, @study, @assay, @data_file, @model, @sop,
     @publication, @sample, @organism, @strain, @person, @project, @programme, @institution, @workflow,
     @workflow_run].compact
  end

  # Dynamically generate a test for each query in sparql_queries.yml.
  # Each query must execute without error AND return at least one result,
  # ensuring the example seed data is properly reflected in the triple store.
  QUERIES.each do |key, config|
    define_method("test_query_#{key}_returns_results") do
      results = run_query(config['query'])
      assert results.any?, "Query '#{key}' (#{config['title']}) returned no results — check seed data and RDF propagation"
    end
  end

  test 'workflows by country only counts the institutions of the creators that take part in its projects' do
    # the creator also works for a German institution, but through another project the workflow isn't part of
    other_institution = FactoryBot.create(:institution, country: 'DE')
    other_project = FactoryBot.create(:project)
    disable_authorization_checks { @person.add_to_project_and_institution(other_project, other_institution) }
    @person.reload
    assert_includes @person.institutions, other_institution
    [@person, other_institution, other_project].each { |item| @repository.update_rdf(item) }

    query = QUERIES['schema_workflows_by_country']['query']
    results = run_query(query)
    assert_equal [@workflow.rdf_resource], results.map { |result| result[:workflow] }
    assert_equal @institution.title, results.first[:institutions].to_s

    assert_empty run_query(query.sub('"GB"', '"DE"')).to_a
  ensure
    [other_institution, other_project].compact.each { |item| item.delete_rdf_file if item.rdf_supported? }
  end

  test 'publications query gives the details of a publication' do
    results = run_query(QUERIES['publications']['query'])
    assert_equal 1, results.count
    result = results.first
    assert_equal @publication.rdf_resource, result[:publication]
    assert_equal @publication.title, result[:name].to_s
    assert_equal '2017-10-10', result[:published].to_s
    assert_equal 'Journal of Things', result[:journal].to_s
    assert_equal 'https://doi.org/10.5072/abcd', result[:doi].to_s
    assert_equal @person.name, result[:authors].to_s
  end

  test 'workflow runs by project query gives the workflow and project of a run' do
    results = run_query(QUERIES['schema_workflow_runs_by_project']['query'])
    assert_equal 1, results.count
    result = results.first
    assert_equal @workflow_run.rdf_resource, result[:run]
    assert_equal 'Run of Sort lines on input.txt', result[:name].to_s
    assert_equal @workflow.rdf_resource, result[:workflow]
    assert_equal @workflow.title, result[:workflowName].to_s
    assert_equal @project.rdf_resource, result[:project]
    assert_equal @project.title, result[:projectName].to_s
  end

  test 'workflow run crates query gives the run and profiles of a crate' do
    results = run_query(QUERIES['schema_workflow_run_crates']['query'])
    assert_equal 1, results.count
    result = results.first
    assert_equal RDF::URI("#{@workflow_run.rdf_seek_id}/crate/"), result[:crate]
    assert_equal 'Run of Sort lines on input.txt', result[:name].to_s
    assert_equal @workflow_run.rdf_resource, result[:run]
    assert_equal RDF::URI("#{@workflow_run.rdf_seek_id}/crate/packed.cwl"), result[:mainWorkflow]
    assert_equal ['https://w3id.org/ro/wfrun/process/0.5', 'https://w3id.org/ro/wfrun/workflow/0.5'],
                 result[:profiles].to_s.split(', ').sort
  end

  test 'workflow run inputs and outputs query gives their urls and values' do
    results = run_query(QUERIES['schema_workflow_run_inputs_outputs']['query'])
    # Virtuoso gives a boolean value as 1
    rows = results.map do |r|
      value = r[:value]&.to_s
      [r[:direction].to_s, r[:parameter].to_s, r[:url]&.to_s, value == '1' ? 'true' : value]
    end.sort
    assert_equal [['input', 'input_file', 'https://example.com/data/input.txt', nil],
                  ['input', 'reverse', nil, 'true'],
                  ['output', 'output_file', 'https://example.com/data/output.txt', nil]], rows
    assert(results.all? { |r| r[:run] == @workflow_run.rdf_resource })
  end

  private

  # note the option is :graph - anything else is silently ignored, and the query would then run
  # against the union of every graph in the store
  def run_query(sparql)
    client = SPARQL::Client.new(@repository.get_configuration.uri,
                                graph: @repository.get_configuration.private_graph)
    client.query(sparql)
  end
end
