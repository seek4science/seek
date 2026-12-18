require 'test_helper'
require 'minitest/mock'

class RdfRegenerateAllJobTest < ActiveSupport::TestCase
  test 'queues rdf generation for every rdf capable item' do
    project = FactoryBot.create(:project)
    person = FactoryBot.create(:person)
    sop = FactoryBot.create(:sop)
    RdfGenerationQueue.delete_all

    assert_enqueued_jobs(1, only: RdfGenerationJob) do
      RdfRegenerateAllJob.perform_now
    end

    [project, person, sop].each do |item|
      entry = RdfGenerationQueue.find_by(item: item)
      assert entry, "#{item.class.name} should be queued"
      refute entry.refresh_dependents
    end
    assert_equal Seek::Util.rdf_capable_types.sum(&:count), RdfGenerationQueue.count
  end

  test 'clears the triple store' do
    cleared = false
    Seek::Rdf::RdfRepository.instance.stub(:clear_all, -> { cleared = true }) do
      RdfRegenerateAllJob.perform_now
    end

    assert cleared
  end

  test 'retries in 5 minutes if clearing the triple store fails' do
    RdfGenerationQueue.delete_all

    freeze_time do
      Seek::Rdf::RdfRepository.instance.stub(:clear_all, -> { raise 'store unavailable' }) do
        assert_enqueued_with(job: RdfRegenerateAllJob, at: 5.minutes.from_now) do
          assert_no_enqueued_jobs(only: RdfGenerationJob) do
            RdfRegenerateAllJob.perform_now
          end
        end
      end
    end

    assert_empty RdfGenerationQueue.all
  end

  test 'retries with increasing delays, then reports the error without regenerating if clearing keeps failing' do
    FactoryBot.create(:sop)
    RdfGenerationQueue.delete_all
    attempts = 0
    reported = []

    failing_clear = lambda do
      attempts += 1
      raise 'store unavailable'
    end

    freeze_time do
      Seek::Rdf::RdfRepository.instance.stub(:clear_all, failing_clear) do
        Seek::Errors::ExceptionForwarder.stub(:send_notification, ->(exception, *) { reported << exception }) do
          assert_no_enqueued_jobs(only: RdfGenerationJob) do
            perform_enqueued_jobs(only: RdfRegenerateAllJob) do
              RdfRegenerateAllJob.perform_later
            end
          end
        end
      end

      delays = performed_jobs.filter_map { |job| job[:at] }.map { |at| (Time.at(at) - Time.current).round }
      assert_equal [5.minutes, 10.minutes, 20.minutes].map(&:to_i), delays
    end

    assert_equal RdfRegenerateAllJob::ATTEMPTS, attempts
    assert_equal ['store unavailable'], reported.map(&:message)
    assert_empty RdfGenerationQueue.all
  end
end
