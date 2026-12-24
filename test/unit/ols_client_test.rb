require 'test_helper'

class OlsClientTest < ActiveSupport::TestCase
  test 'parse and normalize configured OLS sources' do
    sources = Ebi::OlsClient.parse_sources(
      "Local OLS | HTTP://OLS.LOCAL:80/ols4/\nEBI OLS4 | #{Ebi::OlsClient::ROOT_URL}"
    )

    assert_equal [
      { name: 'Local OLS', base_url: 'http://ols.local/ols4' },
      { name: 'EBI OLS4', base_url: Ebi::OlsClient::ROOT_URL }
    ], sources
  end

  test 'reject invalid and duplicate OLS sources' do
    assert_raises(ArgumentError) { Ebi::OlsClient.parse_sources('Local OLS | javascript:alert(1)') }
    assert_raises(ArgumentError) do
      Ebi::OlsClient.parse_sources("Local OLS | http://ols.local\nSame URL | http://ols.local/")
    end
    assert_raises(ArgumentError) do
      Ebi::OlsClient.parse_sources("Local OLS | http://ols.local\nSame Host | http://OLS.LOCAL/")
    end
  end

  test 'load ontology choices from the selected source with pagination' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"
    Rails.cache.delete(cache_key)
    page1 = {
      _embedded: { ontologies: [{ config: { title: 'Neuroscience', namespace: 'neuro' } }] },
      _links: { next: { href: "#{source_url}/api/ontologies?page=1&size=500" } }
    }.to_json
    page2 = {
      _embedded: { ontologies: [{ config: { title: 'Genomics', namespace: 'gen' } }] }
    }.to_json

    stub_request(:get, "#{source_url}/api/ontologies?size=500")
      .to_return(body: page1, status: 200, headers: { 'Content-Type' => 'application/json' })
    stub_request(:get, "#{source_url}/api/ontologies?page=1&size=500")
      .to_return(body: page2, status: 200, headers: { 'Content-Type' => 'application/json' })

    assert_equal [['Genomics', 'gen'], ['Neuroscience', 'neuro']], Ebi::OlsClient.ontology_choices(source_url)
  end

  test 'ontologies does not retain stale in-memory state after cache is cleared' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"
    Rails.cache.delete(cache_key)

    first = { _embedded: { ontologies: [{ config: { title: 'First', namespace: 'first' } }] } }.to_json
    second = { _embedded: { ontologies: [{ config: { title: 'Second', namespace: 'second' } }] } }.to_json
    stub_request(:get, "#{source_url}/api/ontologies?size=500")
      .to_return(body: first, status: 200, headers: { 'Content-Type' => 'application/json' })
      .then
      .to_return(body: second, status: 200, headers: { 'Content-Type' => 'application/json' })

    assert_equal [['First', 'first']], Ebi::OlsClient.ontology_choices(source_url)
    Rails.cache.delete(cache_key)
    assert_equal [['Second', 'second']], Ebi::OlsClient.ontology_choices(source_url)
  end

  test 'reject off-origin and path-escaping pagination links' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"

    ['http://169.254.169.254/latest/meta-data', 'http://ols.local/admin/secret',
     'https://ols.local/ols4/api/ontologies?page=1'].each do |bad_next|
      Rails.cache.delete(cache_key)
      page1 = {
        _embedded: { ontologies: [{ config: { title: 'Neuroscience', namespace: 'neuro' } }] },
        _links: { next: { href: bad_next } }
      }.to_json
      stub_request(:get, "#{source_url}/api/ontologies?size=500")
        .to_return(body: page1, status: 200, headers: { 'Content-Type' => 'application/json' })

      assert_raises(ArgumentError) { Ebi::OlsClient.ontology_choices(source_url) }
    end
  end

  test 'reject repeated pagination URL loop' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"
    Rails.cache.delete(cache_key)

    loop_page = {
      _embedded: { ontologies: [{ config: { title: 'Neuroscience', namespace: 'neuro' } }] },
      _links: { next: { href: "#{source_url}/api/ontologies?size=500" } }
    }.to_json
    stub_request(:get, "#{source_url}/api/ontologies?size=500")
      .to_return(body: loop_page, status: 200, headers: { 'Content-Type' => 'application/json' })

    assert_raises(ArgumentError) { Ebi::OlsClient.ontology_choices(source_url) }
  end

  test 'custom source failure raises instead of falling back to bundled EBI list' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"
    Rails.cache.delete(cache_key)

    stub_request(:get, "#{source_url}/api/ontologies?size=500").to_return(status: 500)

    assert_raises(RestClient::InternalServerError) { Ebi::OlsClient.ontology_choices(source_url) }
  end

  test 'EBI ROOT_URL failure falls back to bundled ontology list' do
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(Ebi::OlsClient::ROOT_URL)}"
    Rails.cache.delete(cache_key)

    stub_request(:get, "#{Ebi::OlsClient::ROOT_URL}/api/ontologies?size=500").to_return(status: 503)

    choices = Ebi::OlsClient.ontology_choices(Ebi::OlsClient::ROOT_URL)
    assert choices.present?
  end

  test 'fetch descendants from the selected source' do
    source_url = 'http://ols.local/ols4'
    term_iri = 'http://neuro.local/term/1'
    cache_key = "ols_terms_#{Digest::SHA256.hexdigest(source_url)}_neuro_#{term_iri}"
    Rails.cache.delete(cache_key)
    response = { iri: term_iri, ontology_name: 'neuro', label: 'Neuron', has_children: false }.to_json

    stub_request(:get, %r{#{source_url}/api/ontologies/neuro/terms/})
      .to_return(body: response, status: 200, headers: { 'Content-Type' => 'application/json' })

    terms = Ebi::OlsClient.new(source_url).all_descendants('neuro', term_iri)
    assert_equal [{ iri: term_iri, label: 'Neuron', description: nil }], terms
  end

  test 'fetch_json passes explicit open and read timeouts' do
    source_url = 'http://ols.local/ols4/api/ontologies?size=500'
    captured_options = nil

    RestClient::Request.stub :execute, lambda { |options|
      captured_options = options
      { _embedded: { ontologies: [] } }.to_json
    } do
      Ebi::OlsClient.fetch_json(source_url)
    end

    assert_equal :get, captured_options[:method]
    assert_equal source_url, captured_options[:url]
    assert_equal Ebi::OlsClient::OPEN_TIMEOUT, captured_options[:open_timeout]
    assert_equal Ebi::OlsClient::READ_TIMEOUT, captured_options[:read_timeout]
  end
end
