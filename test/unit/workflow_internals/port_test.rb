require 'test_helper'

class PortTest < ActiveSupport::TestCase
  test 'optional when the type includes null' do
    port = WorkflowInternals::Input.new(nil, id: 'x', type: [{ 'type' => 'null' }, { 'type' => 'int' }])

    assert port.optional?
    assert_equal [{ 'type' => 'int' }], port.type
  end

  test 'not optional when the type does not include null' do
    port = WorkflowInternals::Input.new(nil, id: 'x', type: [{ 'type' => 'File' }])

    refute port.optional?
    assert_equal [{ 'type' => 'File' }], port.type
  end

  test 'a null type nested in an array does not make the port optional' do
    type = [{ 'type' => 'array', 'items' => [{ 'type' => 'null' }, { 'type' => 'string' }] }]
    port = WorkflowInternals::Output.new(nil, id: 'x', type: type)

    refute port.optional?
    assert_equal type, port.type
  end

  test 'handles null given as a plain string' do
    port = WorkflowInternals::Input.new(nil, id: 'x', type: ['null', { 'type' => 'boolean' }])

    assert port.optional?
    assert_equal [{ 'type' => 'boolean' }], port.type
  end

  test 'handles a missing type' do
    port = WorkflowInternals::Input.new(nil, id: 'x')

    refute port.optional?
    assert_nil port.type
  end
end
