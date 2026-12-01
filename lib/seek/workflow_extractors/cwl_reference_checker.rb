require 'set'

module Seek
  module WorkflowExtractors
    # Checks the references in a CWL document (and in any local CWL documents it references) before it is packed by
    # cwltool. cwltool will resolve `$include`, `$import`, `$mixin` and `run` references to any local file or URL, so
    # only references to files within the given root directory are allowed.
    class CWLReferenceChecker
      # Keys whose values reference another document.
      REFERENCE_KEYS = %w[$include $import $mixin run].freeze
      # Keys whose referenced documents are themselves parsed as CWL/YAML (`$include` just inlines the raw text).
      PARSED_REFERENCE_KEYS = %w[$import $mixin run].freeze
      URI_SCHEME = /\A[a-z][a-z0-9+.\-]*:/i.freeze

      class UnsafeReferenceError < StandardError; end

      def initialize(path, root_dir: File.dirname(path))
        @path = File.absolute_path(path)
        @root_dir = File.absolute_path(root_dir)
      end

      # Returns a message describing the first unsafe reference found, or nil if all references are safe.
      def unsafe_reference
        check_document(@path, Set.new)
        nil
      rescue UnsafeReferenceError => e
        e.message
      end

      private

      def check_document(path, visited)
        return if visited.include?(path)

        visited << path
        begin
          doc = YAML.safe_load(File.read(path), aliases: true)
        rescue Psych::Exception, SystemCallError => e
          # If we can't parse it, we can't check it.
          raise UnsafeReferenceError, "Could not check #{relative(path)}: #{e.class.name}"
        end
        check_node(doc, path, visited)
      end

      def check_node(node, path, visited)
        case node
        when Hash
          node.each do |key, value|
            if REFERENCE_KEYS.include?(key) && value.is_a?(String)
              check_reference(value, path, visited, parse: PARSED_REFERENCE_KEYS.include?(key))
            else
              check_node(value, path, visited) # e.g. an inline `run` process, or nested structures
            end
          end
        when Array
          node.each { |item| check_node(item, path, visited) }
        end
      end

      def check_reference(reference, from, visited, parse:)
        # cwltool treats references as URIs, so decode them as it would (e.g. "%2E%2E" -> "..").
        target = URI::DEFAULT_PARSER.unescape(reference.split('#', 2).first)
        return if target.empty? # Reference within the same document, e.g. "#main"

        if target.match?(URI_SCHEME) || target.start_with?('/', '~', '\\')
          raise UnsafeReferenceError, "Reference not allowed in #{relative(from)}: #{reference}"
        end

        target_path = File.expand_path(target, File.dirname(from))
        unless within_root?(target_path)
          raise UnsafeReferenceError, "Reference outside of workflow directory in #{relative(from)}: #{reference}"
        end

        check_document(target_path, visited) if parse && File.file?(target_path)
      end

      # Is the given path within the root directory, both lexically and after resolving any symlinks?
      def within_root?(path)
        return false unless contained?(@root_dir, path)
        return true unless File.exist?(path)

        contained?(File.realpath(@root_dir), File.realpath(path))
      end

      # Both paths must be absolute and expanded.
      def contained?(dir, path)
        Pathname.new(path).relative_path_from(Pathname.new(dir)).each_filename.first != '..'
      rescue ArgumentError # Handle unrelatable paths, e.g. on different drives.
        false
      end

      def relative(path)
        Pathname.new(path).relative_path_from(Pathname.new(@root_dir)).to_s
      rescue ArgumentError
        File.basename(path)
      end
    end
  end
end
