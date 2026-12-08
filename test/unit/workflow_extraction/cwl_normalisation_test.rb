require 'test_helper'

class CWLNormalisationTest < ActiveSupport::TestCase
  include Seek::WorkflowExtractors::CWLNormalisation

  test 'normalises record fields given as a map or a list' do
    map_form = { 'type' => 'record', 'fields' => { 'a' => 'string?', 'b' => { 'type' => 'File', 'doc' => 'A file' },
                                                   'c' => { 'type' => 'array', 'items' => 'int' } } }
    list_form = { 'type' => 'record',
                  'fields' => [{ 'name' => 'a', 'type' => 'string?' },
                               { 'name' => 'b', 'type' => 'File', 'doc' => 'A file' },
                               { 'name' => 'c', 'type' => { 'type' => 'array', 'items' => 'int' } }] }
    expected_fields = [{ 'type' => 'null' }, { 'type' => 'string' }, { 'type' => 'File' },
                       { 'type' => 'array', 'items' => [{ 'type' => 'int' }] }]

    assert_equal expected_fields, normalise_type(map_form).first['fields']
    assert_equal expected_fields, normalise_type(list_form).first['fields']
  end

  test 'normalising a normalised type leaves it unchanged' do
    [
      'File[]?',
      %w[null string[]],
      { 'type' => 'enum', 'symbols' => %w[a b] },
      { 'type' => 'array', 'items' => ['null', 'File'] },
      { 'type' => 'record', 'fields' => { 'a' => 'string?', 'b' => 'Directory' } }
    ].each do |type|
      normalised = normalise_type(type)
      assert_equal normalised, normalise_type(normalised), "for #{type.inspect}"
    end
  end

  test 'expands shorthand held in a type hash' do
    assert_equal [{ 'type' => 'null' }, { 'type' => 'array', 'items' => [{ 'type' => 'File' }] }],
                 normalise_type([{ 'type' => 'File[]?' }])
  end
end
