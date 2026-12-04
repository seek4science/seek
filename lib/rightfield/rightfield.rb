require 'open4'
require 'rdf/rdfxml'

module Rightfield
  module Rightfield
    JAR_PATH = File.dirname(__FILE__) + '/rightfield-bin.jar'

    # Commands are returned as argv arrays so they are run without a shell.
    def invoke_rdf_command(datafile)
      id = rdf_resource_uri(datafile)
      ['java', '-jar', JAR_PATH.to_s, '-export', '-format', 'rdf', '-id', id.to_s, datafile.content_blob.filepath.to_s]
    end

    def invoke_csv_command(datafile)
      ['java', '-jar', JAR_PATH.to_s, '-export', '-format', 'csv', datafile.content_blob.filepath.to_s]
    end

    def rdf_resource_uri(datafile)
      Seek::Util.routes.data_file_url(datafile)
    end

    def generate_rightfield_csv(datafile)
      Rails.cache.fetch("#{datafile.content_blob.filepath}_rf_csv", expires_in: 30.days) do
        cmd = invoke_csv_command datafile

        output = ''

        begin
          status = Open4.popen4(*cmd) do |_pid, _stdin, stdout, stderr|
            while (line = stdout.gets) != nil
              output << line
            end
            stdout.close

            stderr.close
          end
        rescue SystemCallError => e # e.g. java executable not found
          raise Exception, e.message
        end

        if status.to_i != 0
          # error message is coming out through stdout rather than stderr due to log4j configuration.
          raise Exception, output
        end

        output.strip
      end
    end

    def generate_rightfield_rdf(datafile)
      Rails.cache.fetch("#{datafile.content_blob.filepath}_rf_rdf", expires_in: 30.days) do
        cmd = invoke_rdf_command datafile

        output = ''

        begin
          status = Open4.popen4(*cmd) do |_pid, _stdin, stdout, stderr|
            while (line = stdout.gets) != nil
              output << line
            end
            stdout.close

            stderr.close
          end
        rescue SystemCallError => e # e.g. java executable not found
          raise Exception, e.message
        end

        if status.to_i != 0
          # error message is coming out through stdout rather than stderr due to log4j configuration.
          raise Exception, output
        end

        output.strip
      end
    end

    def generate_rightfield_rdf_graph(datafile)
      rdf = generate_rightfield_rdf datafile
      graph = RDF::Graph.new
      RDF::Reader.for(:rdfxml).new(rdf) do |reader|
        reader.each_statement do |stmt|
          graph << stmt
        end
      end
      graph
    end
  end
end
