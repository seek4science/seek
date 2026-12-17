require 'json'
require 'rest-client'
require 'digest'
require 'uri'

module Ebi
  class OlsClient

    ROOT_URL = 'https://www.ebi.ac.uk/ols4'.freeze
    API_ROOT_URL = "#{ROOT_URL}/api".freeze

    def initialize(base_url = ROOT_URL)
      @base_url = self.class.normalize_base_url(base_url)
    end

    def all_descendants(ontology_id, term_iri)
      key = "ols_terms_#{Digest::SHA256.hexdigest(@base_url)}_#{ontology_id}_#{term_iri}"

      if Rails.cache.exist?(key)
        Rails.logger.debug("[OLS] Cache present for #{key}...")
      end

      res = Rails.cache.fetch(key, expires_in: 7.days) do
        url = "#{api_root_url}/ontologies/#{ontology_id}/terms/#{double_url_encode(term_iri)}"

        self_json = JSON.parse(RestClient.get(url, accept: :json))
        @collected_iris = []
        all_children(self_json)
      end
      Rails.logger.debug("[OLS] Finished fetching all_descendants...")
      return res
    end

    def all_children(term_json, parent_iri = nil)
      @collected_iris << term_json['iri']
      term = { iri: term_json['iri'],
               label: term_json['label'],
               description: term_json['description'] }

      term[:parent_iri] = parent_iri if parent_iri

      url = "#{api_root_url}/ontologies/#{term_json['ontology_name']}/terms/" \
            "#{double_url_encode(term_json['iri'])}/children"
      child_terms = []

      if term_json['has_children']
        loop do
          Rails.logger.debug("[OLS] Fetching #{url}...")
          j = JSON.parse(RestClient.get(url, accept: :json))
          child_terms += (j.dig('_embedded', 'terms') || [])
          url = j.dig('_links', 'next', 'href')
          break unless url
        end
      end

      terms = [term]

      child_terms.each do |child_json|
        next if @collected_iris.include?(child_json['iri'])

        terms += all_children(child_json, term_json['iri'])
      end

      terms
    end

    def self.ontologies(base_url = ROOT_URL)
      base_url = normalize_base_url(base_url)
      @ontologies ||= {}
      return @ontologies[base_url] if @ontologies.key?(base_url)

      ontology_list = begin
        Rails.cache.fetch("ols_ontology_options_#{Digest::SHA256.hexdigest(base_url)}", expires_in: 7.days) do
          url = "#{base_url}/api/ontologies?size=500"
          ontologies = []
          loop do
            response = JSON.parse(RestClient.get(url, accept: :json))
            ontologies += response.dig('_embedded', 'ontologies') || []
            url = response.dig('_links', 'next', 'href')
            break unless url
          end
          { '_embedded' => { 'ontologies' => ontologies } }
        end
      rescue RestClient::Exception, JSON::ParserError, SocketError, SystemCallError, Timeout::Error,
             OpenSSL::SSL::SSLError
        raise unless base_url == ROOT_URL

        nil
      end

      if base_url == ROOT_URL
        ontology_list ||= JSON.parse(File.read(Rails.root.join('config', 'ontologies', 'ebi_ontologies.json')))
      end
      @ontologies[base_url] = ontology_list&.dig('_embedded', 'ontologies') || []
    end

    # processes the JSON to return [ [title, namespace], ... ] filtering any without a title
    def self.ontology_choices(base_url = ROOT_URL)
      opts = ontologies(base_url).map do |ontology|
        [ontology.dig('config', 'title'), ontology.dig('config', 'namespace')]
      end

      opts.sort_by { |o| o[0] || '' }.delete_if{|o| o[0].blank? }
    end

    def self.ontology_keys(base_url = ROOT_URL)
      ontologies(base_url).map { |ontology| ontology.dig('config', 'namespace') }.sort.compact
    end

    def self.sources
      parse_sources(Seek::Config.ols_sources)
    end

    def self.parse_sources(value)
      sources = value.to_s.lines.filter_map do |line|
        next if line.strip.blank?

        name, base_url, extra = line.split('|', 3).map(&:strip)
        if name.blank? || base_url.blank? || extra
          raise ArgumentError, 'Each OLS source must use the format Name | Base URL'
        end

        { name: name, base_url: normalize_base_url(base_url) }
      end

      raise ArgumentError, 'At least one OLS source must be configured' if sources.empty?
      raise ArgumentError, 'OLS source names and base URLs must be unique' if
        sources.map { |source| source[:name].downcase }.uniq.length != sources.length ||
        sources.map { |source| source[:base_url] }.uniq.length != sources.length

      sources
    end

    def self.normalize_base_url(base_url)
      uri = URI.parse(base_url.to_s.strip)
      unless %w[http https].include?(uri.scheme) && uri.host.present? && uri.userinfo.blank? &&
             uri.query.blank? && uri.fragment.blank?
        raise ArgumentError, 'OLS base URL must be an HTTP(S) URL without credentials, query, or fragment'
      end

      uri.to_s.sub(%r{/+\z}, '')
    rescue URI::InvalidURIError
      raise ArgumentError, 'OLS base URL is invalid'
    end

    def self.source_url_configured?(base_url)
      normalized_url = normalize_base_url(base_url)
      sources.any? { |source| source[:base_url] == normalized_url }
    rescue ArgumentError
      false
    end

    def self.resolve_source_url(base_url)
      normalized_url = normalize_base_url(base_url)
      return normalized_url if sources.any? { |source| source[:base_url] == normalized_url }

      raise ArgumentError, 'The selected OLS source is not configured'
    end

    private

    def api_root_url
      "#{@base_url}/api"
    end

    def double_url_encode(id)
      CGI.escape(CGI.escape(id)) # Yes this is correct
    end
  end
end
