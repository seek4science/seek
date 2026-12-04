#Default values required for the automated unit, functional and integration testing to behave as expected.
def load_seek_testing_defaults!
    silence_warnings do
      Settings.defaults[:instance_name] = 'Sysmo SEEK'

      Settings.defaults[:noreply_sender] ="no-reply@sysmo-db.org"
      Settings.defaults[:support_email_address] = 'support@seek.org'

      Settings.defaults[:jws_enabled] = true
      Settings.defaults[:jws_online_root] = "http://jws.sysmo-db.org"
      Settings.defaults[:internal_help_enabled] = false
      Settings.defaults[:external_help_url] = "http://seek4science.github.io/seek/help"

      Settings.defaults[:email_enabled] = true

      Settings.defaults[:auth_lookup_enabled] = false
      Settings.defaults[:project_browser_enabled] = true
      Settings.defaults[:experimental_features_enabled] = true
      Settings.defaults[:filestore_path] = "tmp/testing-filestore"
      Settings.defaults[:tagging_enabled] = true
      Settings.defaults[:authorization_checks_enabled] = true
      Settings.defaults[:modelling_analysis_enabled] = true
      Settings.defaults[:show_as_external_link_enabled] = false
      Settings.defaults[:allow_publications_fulltext] = true
      Settings.defaults[:allow_edit_of_registered_publ] = false
      Settings.defaults[:programme_user_creation_enabled] = true
      Settings.defaults[:programmes_open_for_projects_enabled] = true

      Settings.defaults[:fair_data_station_enabled] = true

      # Types
      Settings.defaults[:collections_enabled] = true
      Settings.defaults[:documents_enabled] = true
      Settings.defaults[:events_enabled] = true
      Settings.defaults[:file_templates_enabled] = true
      Settings.defaults[:human_diseases_enabled] = true
      Settings.defaults[:isa_enabled] = true
      Settings.defaults[:observation_units_enabled] = true
      Settings.defaults[:models_enabled] = true
      Settings.defaults[:organisms_enabled] = true
      Settings.defaults[:programmes_enabled] = true
      Settings.defaults[:publications_enabled] = true
      Settings.defaults[:samples_enabled] = true
      Settings.defaults[:workflows_enabled] = true
      Settings.defaults[:placeholders_enabled] = true
      Settings.defaults[:file_templates_enabled] = true

      Settings.defaults[:instance_link] = 'http://www.sysmo.net'
      Settings.defaults[:application_name] = 'FAIRDOM-SEEK'
      Settings.defaults[:instance_admins_name] = "SysMO-DB"
      Settings.defaults[:instance_admins_link] = "http://www.sysmo-db.org"
      Settings.defaults[:header_image_enabled] = true
      Settings.defaults[:header_image_title] =  "SysMO-DB"
      Settings.defaults[:header_image_link] = "http://www.sysmo-db.org"
      Settings.defaults[:bioportal_api_key]="fish"

      Settings.defaults[:about_instance_link_enabled] = true
      Settings.defaults[:about_instance_admins_link_enabled] = true

      Settings.defaults[:technology_type_ontology_file] = "file:#{Rails.root}/test/fixtures/files/JERM-test.rdf"
      Settings.defaults[:modelling_analysis_type_ontology_file] = "file:#{Rails.root}/test/fixtures/files/JERM-test.rdf"
      Settings.defaults[:assay_type_ontology_file] = "file:#{Rails.root}/test/fixtures/files/JERM-test.rdf"

      Settings.defaults[:doi_minting_enabled]=true
      Settings.defaults[:doi_prefix] = "10.5072"
      Settings.defaults[:doi_suffix] = "Sysmo.SEEK"
      Settings.defaults[:datacite_url] = "https://mds.test.datacite.org/"
      Settings.defaults[:datacite_username] = 'test'
      Settings.defaults[:datacite_password] = 'test'
      Settings.defaults[:time_lock_doi_for] = 0

      Seek::Config.fixed :css_prepended,''
      Seek::Config.fixed :css_appended,''
      Seek::Config.fixed :main_layout,'application'

      Settings.defaults[:recaptcha_enabled] = true

      #enable solr for testing, but use mockup sunspot session
      Settings.defaults[:solr_enabled] = true
      Sunspot.session = SunspotMatchers::SunspotSessionSpy.new(Sunspot.session)

      # the spy has no Solr response behind it, so stub out the spellcheck block alongside the ones it already stubs
      SunspotMatchers::SunspotSearchSpy.class_eval do
        def solr_spellcheck
          {}
        end
      end

      Settings.defaults[:filtering_enabled] = true

      Settings.defaults[:imprint_enabled]= false
      Settings.defaults[:imprint_description]= 'Here is imprint example'

      Settings.defaults[:zenodo_publishing_enabled] = true
      Settings.defaults[:zenodo_api_url] = "https://sandbox.zenodo.org/api"
      Settings.defaults[:zenodo_oauth_url] = "https://sandbox.zenodo.org/oauth"

      Settings.defaults[:block_file_uploads] = false
      Settings.defaults[:cache_remote_files] = true
      Settings.defaults[:max_cachable_size] = 2000
      Settings.defaults[:hard_max_cachable_size] = 50000

      Settings.defaults[:orcid_required] = false
      Settings.defaults[:site_base_host] = "http://localhost:3000"
      Settings.defaults[:session_store_timeout] = 30.minutes

      Settings.defaults[:default_all_visitors_access_type] = Policy::NO_ACCESS
      Settings.defaults[:max_all_visitors_access_type] = Policy::MANAGING

      Settings.defaults[:openbis_enabled] = true
      Settings.defaults[:openbis_debug] = false
      Settings.defaults[:openbis_autosync] = true
      Settings.defaults[:openbis_check_new_arrivals] = true

      Settings.defaults[:nels_enabled] = true
      Settings.defaults[:nels_api_url] = 'https://test-fe.cbu.uib.no/nels-api'
      Settings.defaults[:nels_oauth_url] = 'https://test-fe.cbu.uib.no/oauth2'
      Settings.defaults[:nels_permalink_base] = 'https://test-fe.cbu.uib.no/nels/pages/sbi/sbi.xhtml'
      Settings.defaults[:nels_use_dummy_client] = false

      Settings.defaults[:omniauth_enabled] = true
      Settings.defaults[:omniauth_user_create] = true
      Settings.defaults[:omniauth_user_activate] = true
      Settings.defaults[:omniauth_elixir_aai_enabled] = true
      Settings.defaults[:omniauth_elixir_aai_client_id] = 'xyz'
      Settings.defaults[:omniauth_elixir_aai_secret] = '123'
      Settings.defaults[:omniauth_ldap_enabled] = true
      # See: https://github.com/intridea/omniauth-ldap
      Settings.defaults[:omniauth_ldap_config] = {
          title: "organization-ldap",
          host: 'localhost',
          port: 389,
          method: :plain,
          base: 'DC=example,DC=com',
          uid: 'samaccountname',
          password: '',
          bind_dn: ''
      }
      Settings.defaults[:omniauth_github_enabled] = true
      Settings.defaults[:omniauth_github_client_id] = 'abc'
      Settings.defaults[:omniauth_github_secret] = '456'

      Settings.defaults[:omniauth_oidc_enabled] = true
      Settings.defaults[:omniauth_oidc_name] = 'SEEK Testing OIDC'
      Settings.defaults[:omniauth_oidc_issuer] = 'https://example.com/oidc'
      Settings.defaults[:omniauth_oidc_client_id] = 'def'
      Settings.defaults[:omniauth_oidc_secret] = '789'
      Settings.defaults[:omniauth_oidc_scope] = 'openid email profile'
      Settings.defaults[:omniauth_oidc_groups_enabled] = false
      Settings.defaults[:omniauth_oidc_groups_claim] = 'entitlement'

      Settings.defaults[:ga4gh_trs_api_enabled] = true

      Settings.defaults[:life_monitor_url] = 'https://localhost:8443'
      Settings.defaults[:life_monitor_client_id] = 'fWWLbOAw0pLlRKIWOQlkO4b4'
      Settings.defaults[:life_monitor_client_secret] = 'Ne1kK6NljWRayqzDfgMWBfVplkRGZto6MCjdfhK1jY7r8RVp'
      Settings.defaults[:git_support_enabled] = true
      Settings.defaults[:fair_signposting_enabled] = true
      Settings.defaults[:bio_tools_enabled] = true
      Settings.defaults[:galaxy_instance_default] = 'https://usegalaxy.eu'

      Settings.defaults[:mcp_server_enabled] = true
      Settings.defaults[:mcp_server_id] = 'seek_testing_mcp'
      Settings.defaults[:mcp_server_title] = 'SEEK Testing MCP'
    end
end
