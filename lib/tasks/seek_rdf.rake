# frozen_string_literal: true

require 'rubygems'
require 'rake'
require 'rightfield/rightfield'

namespace :seek_rdf do
  desc 'Queues background jobs, which will update or create the RDF (including sending to a configured triple store) for every compatible item.'
  task(generate: :environment) do
    failed = RdfGenerationQueue.enqueue_all
    puts("Error queuing RDF generation for #{failed.join(', ')} - see the log for details") if failed.any?
  end

  desc 'Clears the triple store, if one is configured, and then queues background jobs to regenerate the RDF for every compatible item.'
  task(regenerate: :environment) do
    Seek::Rdf::RdfRepository.instance.clear_all
    Rake::Task['seek_rdf:generate'].invoke
  end
end
