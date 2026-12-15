require 'test_helper'

class WorkflowRunsHelperTest < ActionView::TestCase
  test 'content size from the crate, as a number or a string of digits' do
    run = FactoryBot.create(:workflow_run)
    assert_equal '12 Bytes', workflow_run_content_size(run, { content_size: 12 })
    assert_equal '1.32 MB', workflow_run_content_size(run, { content_size: '1388215' })
    assert_nil workflow_run_content_size(run, { content_size: 'big' })
    assert_nil workflow_run_content_size(run, {})
  end

  test "content size from the file's DataFile if the crate has none" do
    run = FactoryBot.create(:workflow_run, content_blob: FactoryBot.build(:kevins_example_run_crate))
    run.register_data_files
    data_file = run.input_data_files.detect { |df| df.title == 'pbmc3k.h5' }
    data_file.content_blob.update_column(:file_size, 5_000_000)

    item = run.registrable_files.map(&:last).detect { |i| i[:name] == 'pbmc3k.h5' }
    assert_nil item[:content_size]
    assert_equal '4.77 MB', workflow_run_content_size(run, item)
  end
end
