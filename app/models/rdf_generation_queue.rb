class RdfGenerationQueue < ApplicationRecord
  include ResourceQueue

  def self.enqueue(*items, refresh_dependents: false, priority: DEFAULT_PRIORITY, queue_job: true)
    super(*items, priority: priority, queue_job: queue_job) do |entry|
      # Don't set `refresh_dependents` flag to false if existing record
      entry.refresh_dependents = refresh_dependents if entry.new_record? || refresh_dependents
    end
  end

  # Queues the RDF to be generated (and sent to the triple store, if one is configured) for every item of every RDF
  # capable type, leaving items already queued as they are. Returns the names of any types that couldn't be queued.
  def self.enqueue_all
    return [] unless queue_enabled?

    failed = Seek::Util.rdf_capable_types.sort_by(&:name).filter_map do |type|
      type.in_batches(of: 1000) { |batch| enqueue_ids(type.name, batch.pluck(:id)) }
      nil
    rescue StandardError => e
      Rails.logger.error("Error queuing RDF generation for #{type.name} - #{e.message}")
      type.name
    end
    job_class.new.queue_job
    failed
  end

  # Queues the items of item_type with the given ids, with a single insert, skipping any already queued
  def self.enqueue_ids(item_type, ids)
    ids -= where(item_type: item_type, item_id: ids).pluck(:item_id)
    return if ids.empty?

    now = Time.current
    insert_all(ids.map do |id|
      { item_type: item_type, item_id: id, priority: DEFAULT_PRIORITY, refresh_dependents: false,
        created_at: now, updated_at: now }
    end)
  end
  private_class_method :enqueue_ids

  def self.job_class
    RdfGenerationJob
  end
end
