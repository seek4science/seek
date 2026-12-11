require 'test_helper'

class OlsClientTest < ActiveSupport::TestCase
  test 'parse and normalize configured OLS sources' do
    sources = Ebi::OlsClient.parse_sources("Local OLS | http://ols.local/ols4/\nEBI OLS4 | #{Ebi::OlsClient::ROOT_URL}")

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
  end

  test 'load ontology choices from the selected source' do
    source_url = 'http://ols.local/ols4'
    cache_key = "ols_ontology_options_#{Digest::SHA256.hexdigest(source_url)}"
    Rails.cache.delete(cache_key)
    response = { _embedded: { ontologies: [{ config: { title: 'Neuroscience', namespace: 'neuro' } }] } }.to_json

    RestClient.stub :get, lambda { |url, **_options|
      assert_equal "#{source_url}/api/ontologies?size=1000", url
      response
    } do
      assert_equal [['Neuroscience', 'neuro']], Ebi::OlsClient.ontology_choices(source_url)
    end
  end

  test 'fetch descendants from the selected source' do
    source_url = 'http://ols.local/ols4'
    term_iri = 'http://neuro.local/term/1'
    cache_key = "ols_terms_#{Digest::SHA256.hexdigest(source_url)}_neuro_#{term_iri}"
    Rails.cache.delete(cache_key)
    response = { iri: term_iri, ontology_name: 'neuro', label: 'Neuron', has_children: false }.to_json

    RestClient.stub :get, lambda { |url, **_options|
      assert url.start_with?("#{source_url}/api/ontologies/neuro/terms/")
      response
    } do
      terms = Ebi::OlsClient.new(source_url).all_descendants('neuro', term_iri)
      assert_equal [{ iri: term_iri, label: 'Neuron', description: nil }], terms
    end
  end
end
