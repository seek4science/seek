# Clears the triple store, if one is configured, and then queues the RDF to be generated for every RDF capable item
class RdfRegenerateAllJob < ApplicationJob
  ATTEMPTS = 4
  RETRY_WAIT = ->(executions) { 5.minutes * (2**(executions - 1)) }

  # Clearing and queuing can both be repeated, so a failure is retried after 5, 10, then 20 minutes, in case the store
  # or database was unavailable. If it still fails, the error is reported and the job gives up. Running it again once
  # they are available completes the clear and regenerates the RDF.
  retry_on StandardError, wait: RETRY_WAIT, attempts: ATTEMPTS do |job, error|
    job.report_exception(error, 'Unable to clear the triple store and queue the RDF to be regenerated, after ' \
                                "#{ATTEMPTS} attempts")
  end

  def perform
    Seek::Rdf::RdfRepository.instance.clear_all

    failed = RdfGenerationQueue.enqueue_all
    Rails.logger.error("Error queuing RDF generation for #{failed.join(', ')}") if failed.any?
  end

  def timelimit
    1.hour
  end
end
