require 'test_helper'

class CWLExtractionTest < ActiveSupport::TestCase
  setup do
    @cwl = WorkflowClass.find_by_key('cwl') || FactoryBot.create(:cwl_workflow_class)
  end

  test 'extracts metadata from packed CWL' do
    wf = open_fixture_file('workflows/rp2-to-rp2path-packed.cwl')
    extractor = Seek::WorkflowExtractors::CWL.new(wf)
    metadata = extractor.metadata
    internals = metadata[:internals]

    assert_equal 5, internals[:inputs].length
    assert_equal 3, internals[:outputs].length
    input = internals[:inputs].detect { |i| i[:id] == '#main/max-steps' }
    assert_equal [{ 'type' => 'int' }, { 'type' => 'null' }], input[:type].sort_by { |t| t['type'] }
  end

  test 'extracts metadata from CWL in workflow RO-Crate' do
    wf = open_fixture_file('workflows/rp2.crate.zip')
    extractor = Seek::WorkflowExtractors::ROCrate.new(wf)
    metadata = extractor.metadata
    internals = metadata[:internals]

    assert_equal 5, internals[:inputs].length
    assert_equal 3, internals[:outputs].length
    input = internals[:inputs].detect { |i| i[:id] == '#main/max-steps' }
    assert_equal [{ 'type' => 'int' }, { 'type' => 'null' }], input[:type].sort_by { |t| t['type'] }
    assert_equal 'RetroPath2.0 IBISBA workflow node', metadata[:title]
    assert_equal "RetroPath2.0 builds a reaction network from a set of source compounds to a set of sink compounds. When applied in a retrosynthetic fashion, the source is composed of the target compounds and the sink is composed of the available reactants (for instance in the context of metabolic engineering the sink is the set of native metabolites of a chassis strain). From amongst all the chemical reactions generated using RetroPath2.0 (in the retrosynthetic way), only a subset may effectively link a source to a subset of sink compounds. This sub-network is considered as a scope and is output in dedicated files.", metadata[:description]
    assert_equal ['workflow', 'knime', 'CWL', 'reaction'].sort, metadata[:tags].sort

    author_meta = metadata[:assets_creators_attributes].values
    assert_equal 2, author_meta.length

    first = author_meta.detect { |a| a[:given_name] == 'Thomas' }
    assert first
    assert_equal 'Duigou', first[:family_name]
    assert_nil first[:affiliation]
    assert_nil first[:orcid]
    assert_equal 0, first[:pos]

    second = author_meta.detect { |a| a[:given_name] == 'Stefan' }
    assert second
    assert_equal 'Helfrich', second[:family_name]
    assert_nil second[:affiliation]
    assert_equal 'https://orcid.org/0000-0003-3549-8649', second[:orcid]
    assert_equal 1, second[:pos]

    assert_nil metadata[:other_creators]
  end

  test 'structure test' do
    wf = open_fixture_file('workflows/rp2-to-rp2path-packed.cwl')
    extractor = Seek::WorkflowExtractors::CWL.new(wf)
    metadata = extractor.metadata
    internals = metadata[:internals]

    structure = WorkflowInternals::Structure.new(internals)

    assert_equal 5, structure.inputs.count
    assert_equal 3, structure.outputs.count
    assert_equal 2, structure.steps.count
    assert_equal 6, structure.links.count
  end

  test 'generates diagram' do
    wf = open_fixture_file('workflows/with_quotes.cwl')
    extractor = Seek::WorkflowExtractors::CWL.new(wf)
    diagram = extractor.generate_diagram
    assert diagram.length > 100
    assert diagram[0..256].include?('<svg ')
  end

  test 'parses record input field types correctly' do
    wf = open_fixture_file('workflows/workflow_microbial_annotation.cwl')
    extractor = Seek::WorkflowExtractors::CWL.new(wf)
    metadata = extractor.metadata
    internals = metadata[:internals]

    structure = WorkflowInternals::Structure.new(internals)

    assert_equal 17, structure.inputs.count
    assert_equal 4, structure.outputs.count
    assert_equal 9, structure.steps.count
    assert_equal 57, structure.links.count

    record = structure.inputs.detect { |i| i.id == 'eggnog_dbs' }
    assert record.optional?
    record_type = record.type.first
    assert_equal 'record', record_type['type']
    assert_equal [{ 'type' => 'null' }, { 'type' => 'Directory' },
                  { 'type' => 'null' }, { 'type' => 'File' },
                  { 'type' => 'null' }, { 'type' => 'File' }], record_type['fields']
  end

  test 'expands CWL type shorthand' do
    cwl = <<~CWL
      cwlVersion: v1.2
      class: Workflow
      inputs:
        optional_flag: boolean?
        names: string[]
        optional_files: File[]?
        nested: int[][]
        union:
          type: ['null', 'string?']
        plain: Directory
      outputs: []
      steps: []
    CWL
    metadata = {}
    Seek::WorkflowExtractors::CWL.new(StringIO.new(cwl)).send(:parse_metadata, metadata, cwl)
    types = metadata[:internals][:inputs].to_h { |i| [i[:id], i[:type]] }

    assert_equal [{ 'type' => 'null' }, { 'type' => 'boolean' }], types['optional_flag']
    assert_equal [{ 'type' => 'array', 'items' => [{ 'type' => 'string' }] }], types['names']
    assert_equal [{ 'type' => 'null' }, { 'type' => 'array', 'items' => [{ 'type' => 'File' }] }],
                 types['optional_files']
    assert_equal [{ 'type' => 'array', 'items' => [{ 'type' => 'array', 'items' => [{ 'type' => 'int' }] }] }],
                 types['nested']
    assert_equal [{ 'type' => 'null' }, { 'type' => 'string' }], types['union']
    assert_equal [{ 'type' => 'Directory' }], types['plain']
  end

  test 'joins CWL docs given as a list of strings' do
    cwl = <<~CWL
      cwlVersion: v1.2
      class: Workflow
      inputs:
        listed:
          type: File
          doc: [First line, Second line]
        plain:
          type: File
          doc: Just text
        included:
          type: File
          doc:
            $include: missing.md
      outputs:
        out:
          type: File
          outputSource: step/out
          doc: [Output, docs]
      steps:
        step:
          run: tool.cwl
          in: {}
          out: [out]
          doc: [Step, docs]
    CWL
    metadata = {}
    Seek::WorkflowExtractors::CWL.new(StringIO.new(cwl)).send(:parse_metadata, metadata, cwl)
    internals = metadata[:internals]
    inputs = internals[:inputs].to_h { |i| [i[:id], i[:description]] }

    assert_equal "First line\nSecond line", inputs['listed']
    assert_equal 'Just text', inputs['plain']
    assert_nil inputs['included']
    assert_equal "Output\ndocs", internals[:outputs].first[:description]
    assert_equal "Step\ndocs", internals[:steps].first[:description]
  end

  test 'does not execute shell commands embedded in the file path' do
    marker = "cwl_injection_#{SecureRandom.hex(8)}" # file names can't contain '/', so this is relative to the cwd
    Dir.mktmpdir do |dir|
      path = File.join(dir, "wf.cwl; touch #{marker}; echo .cwl")
      FileUtils.cp(open_fixture_file('workflows/rp2-to-rp2path-packed.cwl').path, path)

      metadata = Seek::WorkflowExtractors::CWL.new(Pathname.new(path)).metadata

      refute File.exist?(marker), 'Shell command in file path was executed'
      assert_equal 5, metadata[:internals][:inputs].length
    end
  ensure
    FileUtils.rm_f(marker) if marker
  end

  test 'packs the CWL from the git repository, not a server file with the same relative path' do
    # Git::Blob#path is a path within the repository. A decoy file at the same path relative to the working directory
    # must not be the one that gets packed.
    dir = "tmp/cwl_decoy_#{SecureRandom.hex(8)}"
    repo_path = "#{dir}/main.cwl"
    FileUtils.mkdir_p(dir)
    File.write(repo_path, <<~CWL)
      cwlVersion: v1.0
      class: Workflow
      inputs:
        decoy: string
      outputs: []
      steps: []
    CWL

    git_version = FactoryBot.create(:git_version)
    disable_authorization_checks do
      git_version.add_file(repo_path, open_fixture_file('workflows/rp2-to-rp2path-packed.cwl'))
      git_version.save!
    end

    metadata = Seek::WorkflowExtractors::CWL.new(git_version.get_blob(repo_path)).metadata
    input_ids = metadata[:internals][:inputs].map { |i| i[:id] }

    assert_equal 5, input_ids.length
    refute_includes input_ids, '#main/decoy'
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  test 'does not include files from outside the workflow directory' do
    Dir.mktmpdir do |dir|
      secret = File.join(dir, 'secret.txt')
      File.write(secret, 'TOP SECRET')
      cwl = "cwlVersion: v1.0\nclass: Workflow\nlabel: test\ndoc:\n  $include: #{secret}\ninputs: []\noutputs: []\nsteps: []\n"

      metadata = Seek::WorkflowExtractors::CWL.new(StringIO.new(cwl)).metadata

      assert_equal 'test', metadata[:title]
      assert_nil metadata[:description]
    end
  end

  test 'includes files from within the workflow directory' do
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'README.txt'), 'A description')
      path = File.join(dir, 'workflow.cwl')
      File.write(path, "cwlVersion: v1.0\nclass: Workflow\ndoc:\n  $include: README.txt\ninputs: []\noutputs: []\nsteps: []\n")

      metadata = Seek::WorkflowExtractors::CWL.new(Pathname.new(path)).metadata

      assert_equal 'A description', metadata[:description]
    end
  end

  test 'does not treat a remote RO-Crate entry as a local file' do
    # A remote entry's #path would download the URL to a temp file, which must not become the reference root.
    extractor = Seek::WorkflowExtractors::CWL.new(StringIO.new(''))
    remote_entry = ::ROCrate::RemoteEntry.new(URI('http://example.com/evil.cwl'))

    assert_nil extractor.send(:local_file_path, remote_entry)
    assert_equal '/crate/workflow.cwl', extractor.send(:local_file_path, ::ROCrate::Entry.new(Pathname.new('/crate/workflow.cwl')))
  end
end
