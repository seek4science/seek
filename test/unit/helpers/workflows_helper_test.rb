require 'test_helper'

# WorkflowsHelper isn't included in the test class, as Minitest would then run its test_status_badge method as a test
class WorkflowsHelperTest < ActiveSupport::TestCase
  delegate :port_types, to: :helpers

  def helpers
    ApplicationController.helpers
  end

  test 'port types of an optional port' do
    port = WorkflowInternals::Input.new(nil, id: 'x', type: [{ 'type' => 'null' }, { 'type' => 'int' }])
    html = Nokogiri::HTML.fragment(port_types(port))

    assert_equal 1, html.css('ul.workflow-port-type.optional').length
    assert_equal ['int'], html.css('li').map(&:text)
  end

  test 'port types of a required port' do
    port = WorkflowInternals::Input.new(nil, id: 'x', type: [{ 'type' => 'File' }])
    html = Nokogiri::HTML.fragment(port_types(port))

    assert_empty html.css('ul.optional')
    assert_equal ['File'], html.css('li').map(&:text)
  end

  test 'port types when the type is missing or only null' do
    [nil, [{ 'type' => 'null' }]].each do |type|
      port = WorkflowInternals::Input.new(nil, id: 'x', type: type)
      html = Nokogiri::HTML.fragment(port_types(port))

      assert_equal 'n/a', html.css('span.none_text').text
    end
  end
end
