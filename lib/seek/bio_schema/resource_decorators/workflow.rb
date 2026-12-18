module Seek
  module BioSchema
    module ResourceDecorators
      # Decorator that provides extensions for a Workflow
      class Workflow < CreativeWork
        WORKFLOW_PROFILE = 'https://bioschemas.org/profiles/ComputationalWorkflow/1.0-RELEASE/'.freeze
        WORKFLOW_TYPE = 'https://bioschemas.org/terms/ComputationalWorkflow'.freeze
        FORMALPARAMETER_PROFILE = 'https://bioschemas.org/profiles/FormalParameter/1.0-RELEASE/'.freeze
        FORMALPARAMETER_TYPE = 'https://bioschemas.org/terms/FormalParameter'.freeze
        INPUT_PROPERTY = 'https://bioschemas.org/terms/input'.freeze
        OUTPUT_PROPERTY = 'https://bioschemas.org/terms/output'.freeze
        # The additionalType of a FormalParameter for each CWL type, using the type names of Workflow RO-Crate
        CWL_ADDITIONAL_TYPES = {
          'string' => 'Text',
          'int' => 'Integer',
          'long' => 'Integer',
          'float' => 'Float',
          'double' => 'Float',
          'boolean' => 'Boolean',
          'File' => 'File',
          'stdout' => 'File',
          'stderr' => 'File',
          'Directory' => 'Dataset',
          'Any' => 'DataType',
          'enum' => 'Text',
          'record' => 'PropertyValue'
        }.freeze

        associated_items docs_and_sops: %i[documents sops]

        schema_mappings programming_language: :programmingLanguage,
                        inputs: :input,
                        outputs: :output,
                        sd_publisher: :sdPublisher,
                        maturity: :creativeWorkStatus,
                        docs_and_sops: :documentation

        def context
          super.merge(
            input: INPUT_PROPERTY,
            output: OUTPUT_PROPERTY,
            ComputationalWorkflow: WORKFLOW_TYPE,
            FormalParameter: FORMALPARAMETER_TYPE
          )
        end

        def maturity
          return nil unless resource.maturity_level.present?

          I18n.t("maturity_level.#{resource.maturity_level}")
        end

        def conformance
          WORKFLOW_PROFILE
        end

        def image
          return unless resource.diagram_exists?

          diagram_workflow_url(parent_resource, version: resource.version, **Seek::Config.site_url_options)
        end

        def schema_type
          %w[SoftwareSourceCode ComputationalWorkflow]
        end

        def programming_language
          resource.workflow_class&.ro_crate_metadata
        end

        def inputs
          formal_parameters(resource.inputs, 'inputs')
        end

        def outputs
          formal_parameters(resource.outputs, 'outputs')
        end

        def license
          Seek::License.find(resource.license)&.url
        end

        def sd_publisher
          DataCatalogMockModel.new.provider
        end

        private

        def formal_parameters(properties, group_name)
          wf_name = if title
                      title.downcase.gsub(/[^0-9a-z]/i, '_')
                    else
                      'dummy'
                    end
          properties.collect do |property|
            additional_type = additional_type(property.type)
            {
              "@type": 'FormalParameter',
              "@id": ROCrate::ContextualEntity.format_local_id("#{wf_name}-#{group_name}-#{property.id}"),
              name: property.name.presence || property.nice_id,
              description: description_text(property.description),
              additionalType: additional_type,
              valueRequired: (!property.optional? if group_name == 'inputs' && additional_type),
              "dct:conformsTo": { '@id' => FORMALPARAMETER_PROFILE }
            }.compact
          end
        end

        # A CWL doc can be a string or a list of strings. Anything else, such as an unresolved `$include`, is ignored.
        def description_text(doc)
          doc = doc.join("\n") if doc.is_a?(Array) && doc.all?(String)
          doc.presence if doc.is_a?(String)
        end

        # The additionalType for the types of a port: a single type, a list when there is a choice of types, or nil if
        # none are known. An array is described by the types of its items.
        def additional_type(types)
          additional_types = cwl_additional_types(types)
          additional_types.length > 1 ? additional_types : additional_types.first
        end

        def cwl_additional_types(types)
          Array.wrap(types).flat_map do |type|
            type = { 'type' => type } if type.is_a?(String)
            next [] unless type.is_a?(Hash)

            if type['type'] == 'array'
              cwl_additional_types(type['items'])
            else
              Array(CWL_ADDITIONAL_TYPES[type['type']])
            end
          end.uniq
        end
      end
    end
  end
end
