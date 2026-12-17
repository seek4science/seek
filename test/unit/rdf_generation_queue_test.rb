require 'test_helper'
require 'minitest/mock'

class RdfGenerationQueueTest < ActiveSupport::TestCase
  test 'enqueue all' do
    project = FactoryBot.create(:project)
    sop = FactoryBot.create(:sop)
    RdfGenerationQueue.delete_all
    RdfGenerationQueue.enqueue(project, refresh_dependents: true, priority: 1, queue_job: false)

    assert_enqueued_jobs(1, only: RdfGenerationJob) do
      assert_empty RdfGenerationQueue.enqueue_all
    end

    assert_equal Seek::Util.rdf_capable_types.sum(&:count), RdfGenerationQueue.count

    # already queued, so left as it was
    assert_equal 1, RdfGenerationQueue.where(item: project).count
    entry = RdfGenerationQueue.find_by(item: project)
    assert entry.refresh_dependents
    assert_equal 1, entry.priority

    entry = RdfGenerationQueue.find_by(item: sop)
    refute entry.refresh_dependents
    assert_equal ResourceQueue::DEFAULT_PRIORITY, entry.priority

    # queuing again adds nothing
    assert_no_difference('RdfGenerationQueue.count') do
      RdfGenerationQueue.enqueue_all
    end
  end

  test 'enqueue all reports the types that could not be queued' do
    FactoryBot.create(:sop)
    RdfGenerationQueue.delete_all

    Sop.stub(:in_batches, ->(**) { raise 'failed' }) do
      assert_equal ['Sop'], RdfGenerationQueue.enqueue_all
    end
    assert RdfGenerationQueue.where(item_type: 'Project').exists?
    refute RdfGenerationQueue.where(item_type: 'Sop').exists?
  end
end
