module Seek
  module WorkflowExtractors
    # Normalises CWL types and docs into the form stored in the workflow's metadata column. Normalising an already
    # normalised value leaves it unchanged, so it is also applied when reading metadata stored by earlier versions.
    module CWLNormalisation
      module_function

      # The types as a list of hashes, e.g. `File[]?` becomes
      # `[{ 'type' => 'null' }, { 'type' => 'array', 'items' => [{ 'type' => 'File' }] }]`.
      # The fields of a record are flattened into a single list of their types.
      def normalise_type(types)
        Array.wrap(types).flat_map do |type|
          next expand_type_shorthand(type) if type.is_a?(String)
          next [] unless type.is_a?(Hash)
          next expand_type_shorthand(type['type']) if shorthand?(type['type'])

          t = type.dup
          t['items'] = normalise_type(t['items']) if t.key?('items')
          t['fields'] = normalise_fields(t['fields']) if t.key?('fields')
          t
        end.uniq
      end

      # Expands the CWL type shorthand: `X?` is an optional X and `X[]` is an array of X.
      def expand_type_shorthand(type)
        if type.end_with?('?')
          [{ 'type' => 'null' }] + expand_type_shorthand(type.delete_suffix('?'))
        elsif type.end_with?('[]')
          [{ 'type' => 'array', 'items' => expand_type_shorthand(type.delete_suffix('[]')) }]
        else
          [{ 'type' => type }]
        end
      end

      # The text of a CWL `doc`, which can be a string or a list of strings. Anything else, such as an unresolved
      # `$include`, is ignored.
      def doc_text(doc)
        doc = doc.join("\n") if doc.is_a?(Array) && doc.all?(String)
        doc if doc.is_a?(String)
      end

      def shorthand?(type)
        type.is_a?(String) && type.end_with?('?', '[]')
      end

      # Fields are given in CWL as a map of name to type or field definition, or as a list of field definitions. Once
      # normalised they are a list of types.
      def normalise_fields(fields)
        if fields.is_a?(Hash)
          fields.values.flat_map { |value| normalise_type(field_type(value)) }
        else
          Array(fields).flat_map do |field|
            field.is_a?(Hash) && field.key?('name') ? normalise_type(field_type(field)) : normalise_type(field)
          end
        end
      end

      # The type of a field definition, which is either a type, or a hash holding its type under `type` alongside
      # properties such as `doc`. A hash with `items`, `symbols` or `fields` is a type in its own right.
      def field_type(field)
        return field unless field.is_a?(Hash)
        return field if field.key?('items') || field.key?('symbols') || field.key?('fields')

        field['type']
      end
    end
  end
end
