require 'test_helper'

class WorkflowRunExtractorTest < ActiveSupport::TestCase
  test 'reads a workflow run crate' do
    extractor = Seek::WorkflowRunExtractor.new(fixture_path('workflow-run.crate.zip'))
    assert extractor.valid?
    assert_empty extractor.errors

    assert_equal 'Run of Sort lines', extractor.title
    assert_equal 'Sorting the lines of a text file in reverse order.', extractor.description
    assert_equal 'CC-BY-4.0', extractor.license
    assert_equal Time.utc(2026, 12, 1, 10, 0, 0), extractor.started_at
    assert_equal Time.utc(2026, 12, 1, 10, 5, 30), extractor.ended_at
    assert_equal 'CompletedActionStatus', extractor.action_status
    assert_nil extractor.error_message
    assert_empty extractor.step_actions

    assert_includes extractor.conforms_to, 'https://w3id.org/ro/wfrun/workflow/0.5'
    assert_includes extractor.conforms_to, 'https://w3id.org/ro/wfrun/process/0.5'

    assert_equal({ id: 'https://orcid.org/0000-0002-1825-0097', name: 'Josiah Carberry', type: 'Person' },
                 extractor.agent)
    assert_equal 'packed.cwl', extractor.instrument[:id]
    assert_equal 'Sort lines', extractor.instrument[:name]
  end

  test 'reads inputs and outputs' do
    extractor = Seek::WorkflowRunExtractor.new(fixture_path('workflow-run.crate.zip'))

    inputs = extractor.inputs
    assert_equal 2, inputs.length
    file = inputs.first
    assert_equal 'https://example.com/data/input.txt', file[:id]
    assert_equal 'https://example.com/data/input.txt', file[:url]
    assert_equal 'input.txt', file[:name]
    assert_equal 'File', file[:type]
    assert_equal 'input_file', file[:parameter]
    assert_equal 12, file[:content_size]
    assert_equal 'text/plain', file[:encoding_format]

    value = inputs.last
    assert_equal 'PropertyValue', value[:type]
    assert_equal 'reverse', value[:parameter]
    assert_equal true, value[:value]
    assert_nil value[:url]

    outputs = extractor.outputs
    assert_equal 1, outputs.length
    assert_equal 'https://example.com/data/output.txt', outputs.first[:url]
    assert_equal 'output_file', outputs.first[:parameter]
  end

  test 'reads a provenance run crate within a directory' do
    extractor = Seek::WorkflowRunExtractor.new(fixture_path('provenance-run.crate.zip'))
    assert extractor.valid?

    assert_equal '#run-1', extractor.main_action['@id']
    assert_equal 'Run of Sort lines', extractor.title
    assert_equal 'Run of Sort lines', extractor.main_action['name']
    assert_nil extractor.description
    assert_equal 'FailedActionStatus', extractor.action_status
    assert_equal 'Step reverse failed', extractor.error_message
    assert_nil extractor.ended_at
    assert_empty extractor.outputs
    assert_equal({ id: '#seek-user', name: 'Anne Other', type: 'Person' }, extractor.agent)
    assert_equal(%w[#step-run-sort #step-run-reverse], extractor.step_actions.map { |a| a['@id'] })
    assert_includes extractor.conforms_to, 'https://w3id.org/ro/wfrun/provenance/0.5'
  end

  test 'gives the metadata file as it is in the zip' do
    extractor = Seek::WorkflowRunExtractor.new(fixture_path('workflow-run.crate.zip'))
    json = JSON.parse(extractor.metadata_json)
    assert_equal ['https://w3id.org/ro/crate/1.1/context', 'https://w3id.org/ro/terms/workflow-run/context'],
                 json['@context']
  end

  test 'reads from an IO and a content blob' do
    File.open(fixture_path('workflow-run.crate.zip'), 'rb') do |file|
      assert_equal 'Run of Sort lines', Seek::WorkflowRunExtractor.new(file).title
    end

    blob = FactoryBot.build(:workflow_run_crate)
    assert_equal 'Run of Sort lines', Seek::WorkflowRunExtractor.new(blob).title

    blob.save!
    assert blob.file_exists?
    assert_equal 'Run of Sort lines',
                 Seek::WorkflowRunExtractor.new(ContentBlob.find(blob.id)).title
  end

  test "uses the crate's name as the title if the run has no name" do
    graph = [{ '@id' => 'ro-crate-metadata.json', '@type' => 'CreativeWork', 'about' => { '@id' => './' } },
             { '@id' => './', '@type' => 'Dataset', 'name' => 'A crate', 'mentions' => { '@id' => '#run' } },
             { '@id' => '#run', '@type' => 'CreateAction' }]
    zip = Zip::OutputStream.write_buffer do |out|
      out.put_next_entry('ro-crate-metadata.json')
      out.write({ '@context' => 'https://w3id.org/ro/crate/1.1/context', '@graph' => graph }.to_json)
    end
    zip.rewind

    assert_equal 'A crate', Seek::WorkflowRunExtractor.new(zip).title
  end

  test 'rejects files that are not run crates' do
    {
      'no-action.crate.zip' => "The RO-Crate doesn't describe a run: it has no CreateAction.",
      'not-a-crate.zip' => 'No RO-Crate metadata file was found in the zip.',
      'invalid-json.crate.zip' => "The RO-Crate metadata isn't valid JSON."
    }.each do |file, error|
      extractor = Seek::WorkflowRunExtractor.new(fixture_path(file))
      refute extractor.valid?, "#{file} should not be valid"
      assert_equal [error], extractor.errors
    end

    extractor = Seek::WorkflowRunExtractor.new(StringIO.new('not a zip'))
    refute extractor.valid?
    assert_equal ["The file isn't a valid zip file."], extractor.errors
  end

  private

  def fixture_path(name)
    Rails.root.join('test/fixtures/files/workflow_runs', name).to_s
  end
end
