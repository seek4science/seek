require 'test_helper'

class SampleControlledVocabApiTest < ActionDispatch::IntegrationTest
  # include ReadApiTestSuite
  include WriteApiTestSuite

  def setup
    user_login(FactoryBot.create(:project_administrator))

    disable_authorization_checks do
      @sample_controlled_vocab = SampleControlledVocab.new(title: 'title', description:'some description',
                                                           source_ontology: 'EFO', ols_root_term_uris: 'http://a_uri',
                                                           short_name: 'short_name')

      @sample_controlled_vocab_term = SampleControlledVocabTerm.new(label: 'organism', iri: 'http://some_iri',
                                                                      parent_iri: 'http://another_iri')
      @sample_controlled_vocab.sample_controlled_vocab_terms << @sample_controlled_vocab_term
      @sample_controlled_vocab.save!
    end
  end

  def private_resource
    # setting the key to a known key will make it a system vocab which isn't editable or deletable
    @sample_controlled_vocab.update_column(:key, SampleControlledVocab::SystemVocabs.database_key_for_property(:topics))
    refute @sample_controlled_vocab.can_edit?
    refute @sample_controlled_vocab.can_delete?
    @sample_controlled_vocab
  end

  test 'create with configured OLS source via API' do
    source_url = 'http://ols.local/ols4'
    payload = {
      data: {
        type: 'sample_controlled_vocabs',
        attributes: {
          title: 'API Neuro Vocab',
          source_ontology: 'neuro',
          ols_source_url: "#{source_url}/",
          sample_controlled_vocab_terms_attributes: [{ label: 'Neuron', iri: 'http://neuro.local/term/1' }]
        }
      }
    }

    with_config_value(:ols_sources, "Local OLS | #{source_url}\n") do
      post '/sample_controlled_vocabs.json', params: payload, as: :json
    end

    assert_response :created
    assert_equal source_url, response.parsed_body.dig('data', 'attributes', 'ols_source_url')
  end

  test 'reject unconfigured OLS source via API' do
    payload = {
      data: {
        type: 'sample_controlled_vocabs',
        attributes: {
          title: 'API Bad Source Vocab',
          source_ontology: 'neuro',
          ols_source_url: 'http://attacker.example/ols4'
        }
      }
    }

    with_config_value(:ols_sources, "EBI OLS4 | #{Ebi::OlsClient::ROOT_URL}\n") do
      post '/sample_controlled_vocabs.json', params: payload, as: :json
    end

    assert_response :unprocessable_entity
  end
end
