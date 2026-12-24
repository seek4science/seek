require 'json'
require 'rest-client'
require 'digest'
require 'set'
require 'uri'

module Ebi
  class OlsClient

    ROOT_URL = 'https://www.ebi.ac.uk/ols4'.freeze
    API_ROOT_URL = "#{ROOT_URL}/api".freeze
    OPEN_TIMEOUT = 5
    READ_TIMEOUT = 30
    MAX_ONTOLOGY_PAGES = 100
    MAX_TERM_PAGES = 1000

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

        self_json = self.class.fetch_json(url)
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
      child_terms = if term_json['has_children']
                      self.class.fetch_paginated_embedded(url, @base_url, 'terms', max_pages: MAX_TERM_PAGES)
                    else
                      []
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

      ontology_list = begin
        Rails.cache.fetch("ols_ontology_options_#{Digest::SHA256.hexdigest(base_url)}", expires_in: 7.days) do
          ontologies = fetch_paginated_embedded("#{base_url}/api/ontologies?size=500", base_url, 'ontologies',
                                                max_pages: MAX_ONTOLOGY_PAGES)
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
      ontology_list&.dig('_embedded', 'ontologies') || []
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

    def self.fetch_json(url)
      response = RestClient::Request.execute(
        method: :get,
        url: url,
        headers: { accept: :json },
        open_timeout: OPEN_TIMEOUT,
        read_timeout: READ_TIMEOUT
      )
      JSON.parse(response)
    end

    def self.fetch_paginated_embedded(initial_url, base_url, embedded_key, max_pages:)
      url = initial_url
      visited = Set.new
      items = []

      loop do
        raise ArgumentError, 'OLS pagination URL repeated' unless visited.add?(url)
        raise ArgumentError, 'OLS pagination exceeded maximum page limit' if visited.size > max_pages

        Rails.logger.debug("[OLS] Fetching #{url}...")
        response = fetch_json(url)
        items += response.dig('_embedded', embedded_key) || []

        next_url = response.dig('_links', 'next', 'href')
        break if next_url.blank?

        url = validate_pagination_url!(next_url, base_url)
      end

      items
    end

    def self.validate_pagination_url!(next_url, base_url)
      base_uri = URI.parse(normalize_base_url(base_url))
      next_uri = URI.parse(next_url.to_s.strip)
      next_scheme = next_uri.scheme&.downcase
      unless %w[http https].include?(next_scheme) &&
             next_uri.host.present? &&
             next_uri.userinfo.blank?
        raise ArgumentError, 'OLS pagination URL is invalid'
      end

      api_path = "#{base_uri.path}/api"
      same_origin = next_scheme == base_uri.scheme &&
                    next_uri.host.downcase == base_uri.host &&
                    next_uri.port == base_uri.port
      valid_path = next_uri.path == api_path || next_uri.path.start_with?("#{api_path}/")

      unless same_origin && valid_path
        raise ArgumentError, 'OLS pagination URL does not match the configured OLS source'
      end

      next_uri.to_s
    rescue URI::InvalidURIError
      raise ArgumentError, 'OLS pagination URL is invalid'
    end

    def self.normalize_base_url(base_url)
      uri = URI.parse(base_url.to_s.strip)
      scheme = uri.scheme&.downcase
      unless %w[http https].include?(scheme) && uri.host.present? && uri.userinfo.blank? &&
             uri.query.blank? && uri.fragment.blank?
        raise ArgumentError, 'OLS base URL must be an HTTP(S) URL without credentials, query, or fragment'
      end

      uri.scheme = scheme
      uri.host = uri.host.downcase
      uri.normalize.to_s.sub(%r{/+\z}, '')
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
