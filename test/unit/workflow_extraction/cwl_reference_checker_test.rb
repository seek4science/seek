require 'test_helper'

class CWLReferenceCheckerTest < ActiveSupport::TestCase
  setup do
    @base = Dir.mktmpdir
    @root = File.join(@base, 'root')
    FileUtils.mkdir_p(File.join(@root, 'tools'))
    File.write(File.join(@base, 'outside.txt'), 'outside')
    File.write(File.join(@root, 'README.txt'), 'readme')
    File.write(File.join(@root, 'tools', 'tool.cwl'), "cwlVersion: v1.0\nclass: CommandLineTool\ninputs: []\noutputs: []\n")
  end

  teardown do
    FileUtils.rm_rf(@base)
  end

  test 'allows references within the root directory' do
    assert_nil unsafe_reference(<<~CWL)
      doc:
        $include: README.txt
      steps:
        a:
          run: tools/tool.cwl
        b:
          run: '#inline'
        c:
          run: ./tools/../tools/tool.cwl#main
    CWL
  end

  test 'allows references from a subdirectory to elsewhere within the root directory' do
    File.write(File.join(@root, 'tools', 'nested.cwl'), "doc:\n  $include: ../README.txt\n")

    assert_nil unsafe_reference("steps:\n  a:\n    run: tools/nested.cwl\n")
  end

  test 'refuses absolute paths' do
    assert_match(/not allowed/, unsafe_reference("doc:\n  $include: #{File.join(@base, 'outside.txt')}\n"))
    assert_match(/not allowed/, unsafe_reference("steps:\n  a:\n    run: /etc/hostname\n"))
  end

  test 'refuses URLs' do
    assert_match(/not allowed/, unsafe_reference("doc:\n  $include: file:///etc/hostname\n"))
    assert_match(/not allowed/, unsafe_reference("doc:\n  $include: http://localhost/secret\n"))
    assert_match(/not allowed/, unsafe_reference("requirements:\n  - $import: https://example.com/types.yml\n"))
  end

  test 'refuses home directory references' do
    assert_match(/not allowed/, unsafe_reference("doc:\n  $include: ~/.ssh/id_rsa\n"))
  end

  test 'refuses references outside the root directory' do
    assert_match(/outside of workflow directory/, unsafe_reference("doc:\n  $include: ../outside.txt\n"))
    assert_match(/outside of workflow directory/, unsafe_reference("doc:\n  $include: tools/../../outside.txt\n"))
  end

  test 'refuses percent-encoded references outside the root directory' do
    assert_match(/outside of workflow directory/, unsafe_reference("doc:\n  $include: '%2E%2E/outside.txt'\n"))
    assert_match(/not allowed/, unsafe_reference("doc:\n  $include: '%2Fetc%2Fhostname'\n"))
  end

  test 'refuses references through symlinks pointing outside the root directory' do
    File.symlink(File.join(@base, 'outside.txt'), File.join(@root, 'link.txt'))

    assert_match(/outside of workflow directory/, unsafe_reference("doc:\n  $include: link.txt\n"))
  end

  test 'refuses unsafe references in referenced documents' do
    File.write(File.join(@root, 'tools', 'bad.cwl'), "doc:\n  $include: /etc/hostname\n")

    assert_match(%r{tools/bad.cwl.*/etc/hostname}, unsafe_reference("steps:\n  a:\n    run: tools/bad.cwl\n"))
  end

  test 'refuses unsafe references in inline processes' do
    assert_match(/not allowed/, unsafe_reference("steps:\n  a:\n    run:\n      class: CommandLineTool\n      doc:\n        $include: /etc/hostname\n"))
  end

  test 'refuses documents it cannot parse' do
    assert_match(/Could not check/, unsafe_reference("doc: [unclosed\n"))
  end

  test 'refuses prefixed and IRI reference keys' do
    File.write(File.join(@base, 'outside.cwl'), "cwlVersion: v1.0\nclass: CommandLineTool\ninputs: []\noutputs: []\n")

    assert_match(/outside of workflow directory/, unsafe_reference("steps:\n  a:\n    cwl:run: ../outside.cwl\n"))
    assert_match(/outside of workflow directory/,
                 unsafe_reference("steps:\n  a:\n    https://w3id.org/cwl/cwl#run: ../outside.cwl\n"))
    assert_match(/not allowed/, unsafe_reference("hints:\n  - $mixin: /etc/hostname\n"))
  end

  test 'refuses an id that is a URL or absolute path' do
    assert_match(/not allowed/, unsafe_reference("id: file:///etc/hostname\n"))
    assert_match(/not allowed/, unsafe_reference("id: http://localhost/secret\n"))
    assert_match(/not allowed/, unsafe_reference("id: /etc/hostname\n"))
    assert_match(/not allowed/, unsafe_reference("'@id': file:///etc/hostname\n"))
  end

  test 'allows a normal id' do
    assert_nil unsafe_reference("id: '#main'\nsteps:\n  a:\n    id: step-a\n")
    assert_nil unsafe_reference("id: my-workflow\n")
  end

  private

  def unsafe_reference(cwl)
    path = File.join(@root, 'main.cwl')
    File.write(path, cwl)
    Seek::WorkflowExtractors::CWLReferenceChecker.new(path, root_dir: @root).unsafe_reference
  end
end
