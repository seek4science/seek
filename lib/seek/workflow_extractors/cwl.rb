require 'open4'
require 'rest-client'

module Seek
  module WorkflowExtractors
    class CWL < Base
      DIAGRAM_PATH = '/graph/%{format}'
      ABSTRACT_CWL_METADATA = {
          "@id" => "#cwl",
          "@type" => "ComputerLanguage",
          "name" => "Common Workflow Language",
          "alternateName" => "CWL",
          "identifier" => { "@id" => "https://w3id.org/cwl/v1.0/" },
          "url" => { "@id" => "https://www.commonwl.org/" }
      }

      def self.file_extensions
        ['cwl']
      end

      def can_render_diagram?
        true
      end

      def generate_diagram
        return @diagram if @diagram

        if @invalid_diagram.nil?
          @diagram = extract_diagram
          @invalid_diagram = false
        end

        @diagram
      rescue StandardError => e
        Rails.logger.error(e)
        @invalid_diagram = true
        nil
      end

      def diagram_generation_error?
        if @invalid_diagram.nil?
          @diagram = extract_diagram
          @invalid_diagram = false
        end

        @invalid_diagram
      rescue StandardError => e
        Rails.logger.error(e)
        @invalid_diagram = true
        @invalid_diagram
      end

      def metadata
        return @metadata if @metadata
        meta = super
        tmp_dir = nil
        path = local_file_path(@io)
        if path
          cwl_string = nil
          root_dir = cwl_root_dir(path)
        else
          cwl_string = @io.read
          # Write to an empty directory, so there is nothing else alongside it that the CWL could reference.
          tmp_dir = Dir.mktmpdir('cwl')
          path = File.join(tmp_dir, 'workflow.cwl')
          File.binwrite(path, cwl_string)
          root_dir = tmp_dir
        end

        packed_cwl_string = ''
        # cwltool will follow references to any file or URL when packing, so check them first.
        err = CWLReferenceChecker.new(path, root_dir: root_dir).unsafe_reference
        if err
          status = nil
        else
          err = ''
          cmd = Seek::Util.python_exec('-m', 'cwltool', '--skip-schemas', '--quiet', '--enable-dev', '--non-strict',
                                       '--pack', File.absolute_path(path))
          status = Open4.popen4(*cmd) do |_pid, _stdin, stdout, stderr|
            while (line = stdout.gets) != nil
              packed_cwl_string << line
            end
            err = stderr.read.strip
            stdout.close
            stderr.close
          end
        end

        if status&.success? && packed_cwl_string.length.positive?
          cwl_string = packed_cwl_string
        else
          cwl_string ||= @io.read
          Rails.logger.error("CWL packing failed, using given CWL instead. Error was: #{err}")
        end

        parse_metadata(meta, cwl_string)

        @metadata = meta
      ensure
        FileUtils.remove_entry(tmp_dir) if tmp_dir
      end

      private

      # The path of the CWL file on the local filesystem, if it exists.
      def local_file_path(io)
        case io
        when Pathname
          io.to_s
        when File, Tempfile
          io.path
        when ::ROCrate::Entry
          # Absolute path within the extracted crate. A remote entry's #path downloads the URL to a temp file, so
          # skip it - reading it as a plain IO instead keeps the reference root as an isolated temp directory.
          io.path unless io.remote?
        end
      end

      # The directory that the CWL file may reference other files within. For a CWL file in an RO-Crate, this is the root of
      # the crate (the nearest directory containing the crate's metadata file), otherwise just the file's directory.
      def cwl_root_dir(path)
        dir = File.dirname(File.absolute_path(path))
        if @io.is_a?(::ROCrate::Entry)
          Pathname.new(dir).ascend do |d|
            return d.to_s if %w[ro-crate-metadata.json ro-crate-metadata.jsonld].any? { |m| d.join(m).exist? }
          end
        end

        dir
      end

      def extract_diagram
        f = Tempfile.new('diagram.dot')
        wf = WorkflowInternals::Structure.new(metadata[:internals])
        Seek::WorkflowExtractors::CWLDotGenerator.new(f).write_graph(wf)
        f.rewind
        out = ''
        err = ''
        Open4.open4('dot -Tsvg') do |pid, stdin, stdout, stderr|
          stdin.puts(f.read)
          stdin.close
          out = stdout.read
          err = stderr.read
          stdout.close
          stderr.close
        end
        Rails.logger.error(err) if err.length > 0
        out
      end

      def parse_metadata(existing_metadata, yaml_or_json_string)
        cwl = YAML.load(yaml_or_json_string)
        cwl = (cwl['$graph'].detect { |w| w['id'] == '#main' } || {}) if cwl.key?('$graph')

        # Ignore any values that aren't text, e.g. unresolved `$include`s
        label = cwl['label']
        existing_metadata[:title] = label if label.is_a?(String)
        doc = doc_text(cwl['doc'])
        existing_metadata[:description] = doc if doc
        if cwl.key?('s:license')
          existing_metadata[:license] = Seek::License.normalize(cwl['s:license'])
        end

        existing_metadata[:internals] = {
          inputs: [],
          outputs: [],
          steps: [],
          links: []
        }

        existing_metadata[:internals][:inputs] = normalise(cwl['inputs']).map do |input|
          { id: input['id'], name: input['label'], description: doc_text(input['doc']), type: normalise_type(input['type']), default_value: input['default'] }
        end

        existing_metadata[:internals][:outputs] = normalise(cwl['outputs']).map do |output|
          { id: output['id'], name: output['label'], description: doc_text(output['doc']), type: normalise_type(output['type']), source_ids: output['outputSource'] ? Array(output['outputSource']) : [] }
        end

        existing_metadata[:internals][:steps] = normalise(cwl['steps']).map do |step|
          existing_metadata[:internals][:links] += build_links(step)
          { id: step['id'], name: step['label'], description: doc_text(step['doc']), sink_ids: extract_sinks(step['out'], step['id']) }
        end
      end

      # The text of a CWL `doc`, which can be a string or a list of strings. Anything else, such as an unresolved
      # `$include`, is ignored.
      def doc_text(doc)
        doc = doc.join("\n") if doc.is_a?(Array) && doc.all?(String)
        doc if doc.is_a?(String)
      end

      # Normalise array or map-style lists of things and return an array of hashes.
      # @return [Array{Hash}]
      def normalise(array_or_hash, key_field: 'id', value_field: 'type')
        if array_or_hash.is_a?(Hash)
          o = []
          array_or_hash.each do |key, value|
            if value.is_a?(String)
              o << { key_field => key, value_field => value }
            else
              o << value.merge(key_field => key)
            end
          end
          return o
        end

        array_or_hash || []
      end

      def build_links(step)
        i = step['in']
        return [] if i.nil?

        if i.is_a?(Hash)
          i = i.flat_map do |id, source|
            (source.is_a?(Array) ? source : [source]).map do |s|
              if s.is_a?(String)
                { 'id' => id, 'source' => s }
              else
                s['id'] ||= id
                s
              end
            end
          end
        end

        Array(i).flat_map do |s|
          (s['source'].is_a?(Array) ? s['source'] : [s['source']]).map do |source|
            { id: s['id'], source_id: source, sink_id: step['id'], name: s['label'], default_value: s['default'] }
          end
        end
      end

      def extract_sinks(obj, id)
        obj.map do |o|
          sink = o.is_a?(Hash) ? o['id'] : o
          sink = "#{id}/#{sink}"unless sink.start_with?("#{id}/")
          sink
        end
      end

      def normalise_type(types, tabs = '')
        types = [types] unless types.is_a?(Array)
        types.flat_map do |type|
          next expand_type_shorthand(type) if type.is_a?(String)

          t = type.dup

          if t.key?('items')
            t['items'] = normalise_type(t['items'], tabs + ' ')
          end

          if t.key?('fields')
            f = []
            if t['fields'].is_a?(Hash)
              t['fields'].each do |name, value|
                f << (value.is_a?(String) ? { 'type' => value } : value).merge('name' => name)
              end
            end
            t['fields'] = f.flat_map { |fi| normalise_type(fi['type'], tabs + ' ') }
          end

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
    end
  end
end
