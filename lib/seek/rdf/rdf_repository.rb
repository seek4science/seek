module Seek
  module Rdf
    # This is the base class of all rdf repositories, and can be considered an Abstract class. A subclass specialization
    # is required to support a given repository - an example of which is VirtuosoRepository.
    #
    # the base class must at least implement the methods
    #   get_configuration - supplies a configuration class
    #   get_query_object - supplies class for of Rdf::Query
    #   get_repository_object - supplies an instance of Rdf::Repository
    #
    #   config_filename - the filename (without the full path) of the configuration file, which will be found in config/
    #   enabled_for_environment? - indicates whether the repository has been configured for the given Rails.env
    #
    class RdfRepository
      # provides a singleton instance of the configured repository
      def self.instance
        # TODO: in the future, when/if we support more repository flavours, the instance we return will need to be configurable
        Seek::Rdf::VirtuosoRepository.instance
      end

      # an RDF::Query that can be used to create queries to query the repository
      def query
        get_query_object
      end

      # execute a selection query, which delegates to Rdf::Repository#query
      def select(*args)
        get_repository_object.select(*args)
      end

      # execute a insert query, which delegates to Rdf::Repository#query
      def insert(*args)
        get_repository_object.insert(*args)
      end

      # execute a deletion query, which delegates to Rdf::Repository#query
      def delete(*args)
        get_repository_object.delete(*args)
      end

      # execute a SPARQL update request, which may hold several operations separated by ';'
      def update(*args)
        get_repository_object.update(*args)
      end

      # Sends the item's rdf to its own named graph, and copies it into each of the graphs, recording them in the index
      # graph. Also updates the rdf file.
      def send_rdf(item, graphs = rdf_graph_uris(item), save_file = true)
        if configured? && item.rdf_supported?
          connect_to_repository
          execute_operations(send_operations(item, graphs))
          item.save_rdf_file if save_file
        else
          Rails.logger.warn 'Attempting to send rdf, but not configured'
        end
      end

      # Removes the item's statements from the graphs it was sent to, except those another item also sent, and drops
      # its named graph. Also deletes the rdf file.
      def remove_rdf(item, graphs = aggregate_graph_uris, delete_file = true)
        if configured? && item.rdf_supported?
          connect_to_repository
          execute_operations(remove_operations(item, graphs))
          item.delete_rdf_file if delete_file
        end
      end

      # Replaces the item's rdf in a single update request, and updates the rdf file. The store may not apply the
      # request atomically, but a partial failure is repaired by the next update.
      def update_rdf(item)
        if configured? && item.rdf_supported?
          connect_to_repository
          execute_operations(remove_operations(item, aggregate_graph_uris) +
                             send_operations(item, rdf_graph_uris(item)))
          item.save_rdf_file
        end
      end

      # The named graph holding exactly the statements sent for item, named under #fullest_graph to keep it per instance
      def item_graph_uri(item)
        RDF::URI("#{item_graphs_prefix}#{item.class.base_class.name}/#{item.id}")
      end

      # The named graph recording which graphs each item graph was sent to, as <item graph> dcterms:isPartOf <graph>
      def item_index_graph_uri
        RDF::URI(item_graphs_prefix.chomp('/'))
      end

      def configured?
        File.exist?(config_path) && enabled_for_environment?
      end

      # whether the endpoint is available and responds to requests, even if configured
      def available?
        select('ask where {?s ?p ?o}')
        true
      rescue StandardError => e
        Rails.logger.error("Error trying a simple query: #{e.message}")
        false
      end

      # provides the URI's of any items related to the item - discovered by querying #fullest_graph to find both:
      #  <this_item> ?predicate <related_item>
      # or
      # <related_item> ?predicate <this_item>
      def uris_of_items_related_to(item)
        graph = RDF::URI.new(fullest_graph)
        q = query.select.where([:s, :p, item.rdf_resource]).from(graph)
        results = select(q).collect { |result| result[:s] }

        q = query.select.where([item.rdf_resource, :p, :o]).from(graph)
        results |= select(q).collect { |result| result[:o] }

        results.select { |result| result.is_a?(RDF::URI) }.collect(&:to_s).uniq.reject do |uri|
          uri.start_with?(skolem_iri_prefix)
        end
      end

      # Removes all of SEEK's statements from the repository: drops every item graph, batch_size at a time, then empties
      # the public and private graphs, statement_batch_size statements at a time, so that no single request takes too
      # long on a large store. Finally drops the emptied public, private and index graphs. An interrupted clear can be
      # repeated, as the index lists every item graph not yet dropped.
      def clear_all(batch_size: 500, statement_batch_size: 10_000)
        return unless configured?

        connect_to_repository
        drop_item_graphs(batch_size)
        graphs = aggregate_graph_uris.map { |graph| RDF::URI(graph) }
        graphs.each { |graph| empty_graph(graph, statement_batch_size) }
        execute_operations((graphs + [item_index_graph_uri]).map { |graph| drop_graph_operation(graph) })
      end

      # The item graphs recorded in the index graph, up to limit if given
      def item_graph_uris(limit: nil)
        q = query.select(:g).distinct.where([:g, RDF::Vocab::DC.isPartOf, :o]).from(item_index_graph_uri)
        q = q.limit(limit) if limit
        select(q).map { |result| result[:g] }
      end

      # Abstract methods

      def get_configuration
        raise 'Not implemented: subclass should provide a configuration class'
      end

      def get_query_object
        raise 'Not implemented: subclass should provide a suitable RDF::Query class'
      end

      def get_repository_object
        raise 'Not implemented: subclass should provide a suitable instance of RDF::Repository'
      end

      private

      # Private abstract methods

      def config_filename
        raise 'Not implemented: subclass should provide the name (not path) of the configuration filename'
      end

      def enabled_for_environment?
        raise 'Not implemented: subclass should determine whether a configuration has been set for the current Rails.env'
      end

      def last_rdf_file_path(item)
        path = nil
        path ||= item.rdf_storage_path if File.exist?(item.rdf_storage_path)
        path ||= item.private_rdf_storage_path if File.exist?(item.private_rdf_storage_path)
        path ||= item.public_rdf_storage_path if File.exist?(item.public_rdf_storage_path)
        path
      end

      # Drops the item graphs listed in the index, batch_size at a time. Each batch is removed from the index as it is
      # dropped, so the next query lists the next batch. A graph listed again means it couldn't be removed, so this
      # raises rather than repeating forever.
      def drop_item_graphs(batch_size)
        dropped = []
        until (batch = item_graph_uris(limit: batch_size)).empty?
          stuck = batch.map(&:to_s) & dropped
          raise "Unable to remove item graphs from the index graph: #{stuck.first(5).join(', ')}" if stuck.any?

          execute_operations(batch.flat_map { |item_graph| drop_item_graph_operations(item_graph) })
          dropped = batch.map(&:to_s)
        end
      end

      # Deletes the graph's statements, batch_size at a time, until it is empty
      def empty_graph(graph, batch_size)
        execute_operations([delete_batch_operation(graph, batch_size)]) while graph_has_statements?(graph)
      end

      def graph_has_statements?(graph)
        select(query.select(:s).where(%i[s p o]).from(graph).limit(1)).any?
      end

      def delete_batch_operation(graph, batch_size)
        <<~SPARQL.chomp
          DELETE { GRAPH #{graph.to_base} { ?s ?p ?o } }
          WHERE { { SELECT ?s ?p ?o WHERE { GRAPH #{graph.to_base} { ?s ?p ?o } } LIMIT #{batch_size.to_i} } }
        SPARQL
      end

      # Removes the item graph's entry from the index, and drops the graph
      def drop_item_graph_operations(item_graph)
        ["DELETE WHERE { GRAPH #{item_index_graph_uri.to_base} { #{item_graph.to_base} ?p ?o } }",
         drop_graph_operation(item_graph)]
      end

      def drop_graph_operation(graph)
        "DROP SILENT GRAPH #{graph.to_base}"
      end

      def aggregate_graph_uris
        [get_configuration.public_graph, get_configuration.private_graph].compact
      end

      # The private graph, which holds every item, or the public graph if there is no private graph
      def fullest_graph
        get_configuration.private_graph || get_configuration.public_graph
      end

      def item_graphs_prefix
        "#{fullest_graph}/items/"
      end

      def execute_operations(operations)
        return if operations.empty?

        request = operations.join(" ;\n")
        Rails.logger.debug("SPARQL update: #{request}")
        result = update(request)
        Rails.logger.debug(result)
      end

      # Stores the item's statements in its graph, records the graphs in the index, and copies the statements into them.
      # Stores nothing if there are no graphs, e.g. a private item with only a public graph configured.
      def send_operations(item, graphs)
        return [] if graphs.empty?

        item_graph = item_graph_uri(item)
        part_of = graphs.map { |graph| RDF::Statement.new(item_graph, RDF::Vocab::DC.isPartOf, RDF::URI(graph)) }

        ["INSERT DATA {\n" \
         "  GRAPH #{item_graph.to_base} {\n#{ntriples(skolemize(valid_statements(item)))}  }\n" \
         "  GRAPH #{item_index_graph_uri.to_base} {\n#{ntriples(part_of)}  }\n" \
         '}'] +
          graphs.map do |graph|
            "INSERT { GRAPH #{RDF::URI(graph).to_base} { ?s ?p ?o } } " \
              "WHERE { GRAPH #{item_graph.to_base} { ?s ?p ?o } }"
          end
      end

      # Removes the item's statements from each graph, then drops its graph and index entry.
      def remove_operations(item, graphs)
        item_graph = item_graph_uri(item)
        graphs.map { |graph| remove_from_graph_operation(item_graph, RDF::URI(graph)) } +
          drop_item_graph_operations(item_graph)
      end

      # Removes item_graph's statements from graph, if it was sent there, keeping those another item graph there holds.
      def remove_from_graph_operation(item_graph, graph)
        index_graph = item_index_graph_uri.to_base
        part_of = RDF::Vocab::DC.isPartOf.to_base
        <<~SPARQL.chomp
          DELETE { GRAPH #{graph.to_base} { ?s ?p ?o } }
          WHERE {
            GRAPH #{index_graph} { #{item_graph.to_base} #{part_of} #{graph.to_base} }
            GRAPH #{item_graph.to_base} { ?s ?p ?o }
            FILTER NOT EXISTS {
              GRAPH #{index_graph} { ?other #{part_of} #{graph.to_base} }
              FILTER (?other != #{item_graph.to_base})
              GRAPH ?other { ?s ?p ?o }
            }
          }
        SPARQL
      end

      def valid_statements(item)
        item.to_rdf_graph.statements.select do |statement|
          statement.valid?.tap { |valid| Rails.logger.error("Invalid statement - '#{statement}'") unless valid }
        end
      end

      # Replaces blank nodes with IRIs (https://www.w3.org/TR/rdf11-concepts/#section-skolemization), so they stay
      # connected across requests and can be removed.
      def skolemize(statements)
        iris = Hash.new do |hash, node|
          hash[node] = RDF::URI("#{skolem_iri_prefix}#{SecureRandom.uuid}")
        end
        statements.map do |statement|
          RDF::Statement.new(*statement.to_triple.map { |term| term.node? ? iris[term] : term })
        end
      end

      def skolem_iri_prefix
        Seek::Config.site_base_url.join('.well-known/genid/').to_s
      end

      def ntriples(statements)
        statements.map { |statement| "    #{RDF::NTriples::Writer.serialize(statement)}" }.join
      end

      def rdf_graph_uris(item)
        if item.can_view?(nil)
          [get_configuration.public_graph, get_configuration.private_graph]
        else
          [get_configuration.private_graph]
        end.compact
      end

      def config_path
        File.join(Rails.root, 'config', config_filename)
      end
      end
  end
end
