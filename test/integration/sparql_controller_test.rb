require 'test_helper'
require 'minitest/mock'
require 'triple_store_test_helper'

class SparqlControllerTest < ActionDispatch::IntegrationTest
  include TripleStoreTestHelper

  def setup
    @repository = Seek::Rdf::RdfRepository.instance
    skip('these tests need a configured triple store setup') unless @repository.configured?
    @private_graph = RDF::URI.new @repository.get_configuration.private_graph
    @public_graph = RDF::URI.new @repository.get_configuration.public_graph

    VCR.configure do |c|
      c.allow_http_connections_when_no_cassette = true
    end

  end
  def teardown
    return unless @repository.configured?

    clear_triple_store(@repository)
    VCR.configure do |c|
      c.allow_http_connections_when_no_cassette = false
    end
  end


  test 'get index' do
    path = sparql_index_path
    get path
    assert_response :success
    assert_select '#content .container-fluid' do
      assert_select 'div#error_flash', count: 0
      assert_select 'div.sparql-interface' do
        assert_select 'form[action=?][method=?]', query_sparql_index_path, 'get' do
          assert_select 'textarea.sparql-textarea', text: ''
          assert_select 'select#format option[selected=selected][value=?]', 'html'
        end
        assert_select 'div.sparql-examples select#example-query-select'
      end
    end
  end

  test 'example queries are shown in a panel below the query, as panels or in a dropdown' do
    examples = YAML.safe_load(File.read(Rails.root.join('config', 'sparql_queries.yml')))
    get sparql_index_path
    assert_response :success

    # the examples panel follows the query form
    assert_select 'div.sparql-interface form.sparql-form ~ div.sparql-examples div.panel'

    assert_select 'div.sparql-examples' do
      assert_select 'div.example-view-toggle' do
        assert_select 'button.active[data-example-view=?]', 'panels', text: /Panels/
        assert_select 'button[data-example-view=?]', 'dropdown', text: /Dropdown/
      end

      # the panels view is shown, with each example and a button to use it
      assert_select 'div#example-queries-panels:not([style])' do
        assert_select 'input#query-filter'
        assert_select 'div.example-query', count: examples.size
        examples.each_value do |example|
          assert_select 'div.example-query .query-title', text: example['title']
        end
        buttons = css_select('div#example-queries-panels button.use-query')
        assert_equal examples.values.map { |example| example['query'].strip }, buttons.map { |button| button['data-query'] }
      end

      # the dropdown view is hidden, listing each example, with a hidden preview and a button to use it
      assert_select 'div#example-queries-dropdown[style=?]', 'display: none;' do
        assert_select 'select#example-query-select' do
          assert_select 'option', count: examples.size + 1
          assert_select 'option[value=""]', text: 'Choose an example query...'
        end
        examples.each do |key, example|
          option = css_select("select#example-query-select option[value='#{key}']").first
          assert option, "no option for #{key}"
          assert_equal example['title'], option.text
          assert_equal example['query'].strip, option['data-query']
          assert_equal example['description'], option['data-description']
        end
        assert_select 'div#example-query-preview[style=?]', 'display: none;' do
          assert_select 'pre.query-code'
          assert_select 'button#use-example-query', text: /Use this query/
        end
      end
    end
  end

  test 'params populate the query and format' do
    query = 'This is a sparql query'
    format = 'json'
    get sparql_index_path, params: { sparql_query: query, output_format: format }
    assert_response :success
    assert_select 'div#error_flash', count: 0
    assert_select 'div.sparql-interface' do
      assert_select 'form[action=?][method=?]', query_sparql_index_path, 'get' do
        assert_select 'textarea.sparql-textarea', text: query
        assert_select 'select#format option[selected=selected][value=?]', format
      end
    end
  end

  test 'post sparql query and json response' do
    path = query_sparql_index_path
    create_some_triples
    query = 'SELECT ?datafile ?title
      WHERE {
        ?datafile a <https://schema.org/Dataset> .
        ?datafile <https://schema.org/name> "public data file" .
        ?datafile <https://schema.org/name> ?title .
      }'

    post path, params: { sparql_query: query, format: 'json' }
    assert_response :success
    json = JSON.parse(@response.body)

    assert_equal 1, json['results'].length

    query = 'SELECT ?datafile ?title
      WHERE {
        ?datafile a <https://schema.org/Dataset> .
        ?datafile <https://schema.org/name> "private data file" .
        ?datafile <https://schema.org/name> ?title .
      }'

    post path, params: { sparql_query: query, format: 'json' }
    assert_response :success
    json = JSON.parse(@response.body)

    assert_empty json['results']
    assert_nil json['error']
  end

  test 'post sparql query and html response' do
    path = query_sparql_index_path
    create_some_triples
    query = 'SELECT ?datafile ?title
      WHERE {
        ?datafile a <https://schema.org/Dataset> .
        ?datafile <https://schema.org/name> "public data file" .
        ?datafile <https://schema.org/name> ?title .
      }'

    post path, params: { sparql_query: query }
    assert_response :success
    assert_select 'div#query-error', count: 0

    assert_select 'div#sparql-results table' do
      assert_select 'tbody tr', count: 1
      assert_select 'thead th', count: 2
      assert_select 'td', text: 'public data file', count: 1
    end
  end

  test 'demonstrate that the default public graph can be worked around' do
    path = query_sparql_index_path
    private_df, _public_df = create_some_triples
    query = 'SELECT ?datafile ?title ?graph
      WHERE {
        GRAPH ?graph {
          ?datafile a <https://schema.org/Dataset> .
          ?datafile <https://schema.org/name> "private data file" .
          ?datafile <https://schema.org/name> ?title .
        }
      }'

    post path, params: { sparql_query: query, format: 'json' }
    assert_response :success
    json = JSON.parse(@response.body)

    # found in both the private graph and the data file's own item graph
    assert_equal ['private data file'], json['results'].map { |result| result['title'] }.uniq
    assert_equal ['seek-testing:private', @repository.item_graph_uri(private_df).to_s].sort,
                 json['results'].map { |result| result['graph'] }.sort
    assert_nil json['error']
  end

  test 'post invalid sparql' do
    path = query_sparql_index_path
    create_some_triples

    query = 'SEECT ?datafile ?invalid ?graph
      WHERE {
        GRAPH ?graph {
          ?datafile a <https://schema.org/Dataset> .
          ?datafile <https://schema.org/name> "public data file" .
          ?datafile <https://schema.org/name> ?title .
        }
      }'

    post path, params: { sparql_query: query }
    assert_response :unprocessable_entity
    assert_nil flash[:error] # a query error is shown in the results box

    assert_select 'div#query-error.alert-danger' do
      assert_select 'h4', text:/Query Error/
      assert_select 'pre', text:/SPARQL compiler, line 3: syntax error at 'SEECT'/
    end

    post path, params: { sparql_query: query, format: 'json' }
    assert_response :unprocessable_entity
    json = JSON.parse(@response.body)

    assert_match /SPARQL compiler, line 3: syntax error at 'SEECT'/, json['error']

  end

  # the form is submitted with GET, so the results page can be returned to with the back button without resubmitting
  test 'get sparql query and html response' do
    create_some_triples
    query = 'ask where {?s ?p ?o}'

    get query_sparql_index_path, params: { sparql_query: query }
    assert_response :success
    assert_select 'div#query-error', count: 0
    assert_select 'form[action=?][method=?]', query_sparql_index_path, 'get' do
      assert_select 'textarea.sparql-textarea', text: query
      assert_select 'input[type=submit][name]', count: 0
    end
    assert_select 'div#sparql-results table' do
      assert_select 'tbody td', text: 'true', count: 1
    end

    get query_sparql_index_path, params: { sparql_query: query, format: 'json' }
    assert_response :success
    assert_equal({ 'result' => 'true' }, JSON.parse(@response.body)['results'].first)
  end

  test 'handle single result e.g ask' do
      path = query_sparql_index_path
      create_some_triples
      query = 'ask where {?s ?p ?o}'

      post path, params: { sparql_query: query, format: 'json' }
      assert_response :success
      json = JSON.parse(@response.body)
      expected = {'result' => 'true'}
      assert_equal expected, json['results'].first

      post path, params: { sparql_query: query }
      assert_response :success
      assert_select 'div#sparql-results table' do
        assert_select 'tbody tr', count: 1
        assert_select 'tbody td', text: 'true', count: 1
        assert_select 'thead th', count: 1
        assert_select 'thead th', text:'Result', count: 1
      end

  end

  test 'respond with json when using content negotiation' do
    path = query_sparql_index_path
    create_some_triples
    query = 'ask where {?s ?p ?o}'

    post path, params: { sparql_query: query }, headers: { 'Accept' => 'application/json' }
    assert_response :success
    json = JSON.parse(@response.body)
    expected = {'result' => 'true'}
    assert_equal expected, json['results'].first
  end

  test 'cannot insert with sparql query' do
    id = (DataFile.last&.id || 0) + 1 #get a non existing id
    graph = @repository.get_configuration.public_graph
    count = all_triples_count
    query = "INSERT DATA INTO GRAPH <#{graph}> {
                <http://localhost:3000/data_files/#{id}> <http://jermontology.org/ontology/JERMOntology#description> 'some description' .
            }"

    path = query_sparql_index_path
    post path, params: { sparql_query: query, format: 'json' }

    #should probably be a different response (not authorized) when fixed
    assert_response :unprocessable_entity
    assert_equal count, all_triples_count
    json = JSON.parse(@response.body)
    assert_match /SECURITY: No permission to execute procedure/, json['error']
  end

  test 'cannot delete with sparql query' do
    create_some_triples
    id = DataFile.last.id
    graph = @repository.get_configuration.public_graph
    count = all_triples_count

    query = "DELETE FROM <#{graph}> {
              <http://localhost:3000/data_files/#{id}> ?p ?o .
             } WHERE {
                <http://localhost:3000/data_files/#{id}> ?p ?o .
             }"

    path = query_sparql_index_path
    post path, params: { sparql_query: query, format: 'json' }

    assert_response :unprocessable_entity
    assert_equal count, all_triples_count
    json = JSON.parse(@response.body)
    assert_match /SECURITY: No permission to execute procedure/, json['error']
  end

  test 'describe query returns all the statements about the resource' do
    create_some_triples
    data_file = DataFile.find_by(title: 'public data file')
    resource = data_file.rdf_resource.to_base

    post query_sparql_index_path, params: { sparql_query: "SELECT ?p ?o WHERE { #{resource} ?p ?o }", format: 'json' }
    assert_response :success
    expected = JSON.parse(@response.body)['results'].map { |result| [result['p'], result['o']] }
    assert expected.size > 1

    post query_sparql_index_path, params: { sparql_query: "DESCRIBE #{resource}", format: 'json' }
    assert_response :success
    json = JSON.parse(@response.body)
    assert_nil json['error']
    assert_equal [%w[object predicate subject]], json['results'].map { |statement| statement.keys.sort }.uniq
    described = json['results'].select { |statement| statement['subject'] == data_file.rdf_resource.to_s }
                               .map { |statement| [statement['predicate'], statement['object']] }

    assert_empty expected - described

    post query_sparql_index_path, params: { sparql_query: "DESCRIBE #{resource}" }
    assert_response :success
    assert_select '#sparql-results table thead th', count: 3
    assert_select '#sparql-results table thead th', text: 'Graph name', count: 0
  end

  test 'results table has a column for each variable, in order, even those unbound in the first row' do
    query = 'SELECT ?first ?second WHERE { VALUES (?second ?first) { ("only second" UNDEF) ("two" "one") } }'

    post query_sparql_index_path, params: { sparql_query: query }
    assert_response :success

    assert_select '#sparql-results table' do
      assert_select 'thead th', count: 2
      assert_select 'thead th:nth-child(1)', text: 'First'
      assert_select 'thead th:nth-child(2)', text: 'Second'
      assert_select 'tbody tr', count: 2
      assert_select 'tbody tr:nth-child(1) td:nth-child(1)', text: ''
      assert_select 'tbody tr:nth-child(1) td:nth-child(2)', text: 'only second'
      assert_select 'tbody tr:nth-child(2) td:nth-child(1)', text: 'one'
      assert_select 'tbody tr:nth-child(2) td:nth-child(2)', text: 'two'
    end
  end

  test 'results distinguish IRIs from literals, including literals that are URLs, and links have a tooltip' do
    create_some_triples
    data_file = DataFile.find_by(title: 'public data file')
    iri = data_file.rdf_resource.to_s
    query = %(SELECT ?datafile ?title ?url
      WHERE {
        ?datafile <https://schema.org/name> "public data file" ; <https://schema.org/name> ?title .
        BIND("#{iri}" AS ?url)
      })

    post query_sparql_index_path, params: { sparql_query: query }
    assert_response :success

    assert_select '#sparql-results table tbody tr', count: 1 do
      assert_select 'td', count: 3
      assert_select 'td:nth-child(1) span.sparql-iri[title=?]', 'IRI (node)', text: "<#{iri}>" do
        assert_select 'a.external-link[href=?][data-tooltip=?]', iri, iri, text: iri
      end
      assert_select 'td:nth-child(2) span.sparql-literal', text: 'public data file'
      assert_select 'td:nth-child(3) span.sparql-literal', text: iri do
        assert_select 'a.external-link[href=?]', iri
      end
    end

    post query_sparql_index_path, params: { sparql_query: query, format: 'json' }
    assert_response :success
    result = JSON.parse(@response.body)['results'].first
    assert_equal({ 'datafile' => iri, 'title' => 'public data file', 'url' => iri }, result)
  end

  test 'blank query gives an error without querying the endpoint' do
    path = query_sparql_index_path
    SPARQL::Client.stub(:new, ->(*) { raise 'the endpoint should not be queried' }) do
      ['', "  \n ", nil].each do |query|
        post path, params: { sparql_query: query }
        assert_response :unprocessable_entity
        assert_nil flash[:error]
        assert_select 'div#query-error.alert-danger pre', text: I18n.t('sparql.blank_query_error')
        assert_select 'div#sparql-results', count: 0

        post path, params: { sparql_query: query, format: 'json' }
        assert_response :unprocessable_entity
        json = JSON.parse(@response.body)
        assert_equal I18n.t('sparql.blank_query_error'), json['error']
        assert_empty json['results']
      end
    end
  end

  test 'repository not available' do
    path = query_sparql_index_path
    Seek::Rdf::RdfRepository.instance.stub(:available?, ->(){ false }) do
      get sparql_index_path
      assert_response :success
      assert_equal 'SPARQL endpoint is configured, but not currently available.', flash[:error]
      assert_select 'div#error_flash', text:/SPARQL endpoint is configured, but not currently available/

      query = 'ask where {?s ?p ?o}'
      post path, params: { sparql_query: query }
      assert_response :unprocessable_entity
      assert_equal 'SPARQL endpoint is configured, but not currently available.', flash[:error]
      assert_select 'div#error_flash', text:/SPARQL endpoint is configured, but not currently available/
      assert_empty assigns(:results)

      query = 'ask where {?s ?p ?o}'
      post path, params: { sparql_query: query, format: 'json' }
      assert_response :unprocessable_entity
      assert_empty assigns(:results)
      json = JSON.parse(@response.body)
      assert_match /SPARQL endpoint is configured, but not currently available/, json['error']
    end
  end

  private

  def create_some_triples
    private_df = FactoryBot.create(:max_data_file, title: 'private data file')
    private_df.send_rdf_to_repository

    public_df = FactoryBot.create(:max_data_file, title: 'public data file', policy: FactoryBot.create(:public_policy))
    public_df.send_rdf_to_repository

    [private_df, public_df]
  end

  def all_triples_count
    q = @repository.query.select.where(%i[s p o])
    @repository.select(q).count
  end

end