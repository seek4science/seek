require 'test_helper'

class DecoratorTest < ActiveSupport::TestCase
  test 'Thing' do
    data_file = FactoryBot.create(:data_file)
    data_file.add_annotations('red, green, blue', 'tag', User.first)
    disable_authorization_checks { data_file.save! }

    decorator = Seek::BioSchema::ResourceDecorators::Thing.new(data_file)
    identifier = "http://localhost:3000/data_files/#{data_file.id}"
    context = {
      '@vocab' => Seek::BioSchema::Serializer::SCHEMA_ORG,
      :dct => Seek::BioSchema::Serializer::DCT
    }
    assert_equal identifier, decorator.identifier
    assert_equal identifier, decorator.url
    assert_equal context, decorator.context
    assert_equal %w[blue green red], decorator.keywords.split(',').collect(&:strip).sort

    properties = decorator.attributes.collect(&:property).collect(&:to_s).sort
    assert_equal ['@id', 'description', 'image', 'keywords', 'name', 'url'], properties
  end

  test 'CreativeWork' do
    event = FactoryBot.create(:event, policy: FactoryBot.create(:public_policy))
    publication = FactoryBot.create(:publication, policy: FactoryBot.create(:public_policy))
    document = FactoryBot.create(:document, events: [event],
                                            license: 'CC-BY-4.0', creators: [FactoryBot.create(:person)],
                                            doi: '10.10.10.10/test.1', publications: [publication])
    document.add_annotations('yellow, lorry', 'tag', User.first)
    disable_authorization_checks { document.save! }
    doi_log = travel_to(Time.now + 1.day) do
      AssetDoiLog.create!(asset: document, doi: '10.10.10.10/test.1', asset_version: document.version,
                          action: AssetDoiLog::MINT, user: document.contributor.user)
    end
    document.latest_version.update_column(:doi, '10.10.10.10/test.1')

    decorator = Seek::BioSchema::ResourceDecorators::CreativeWork.new(document)
    identifier = "http://localhost:3000/documents/#{document.id}"
    assert_equal identifier, decorator.identifier
    assert_equal %w[lorry yellow], decorator.keywords.split(',').collect(&:strip).sort
    assert_equal 'https://spdx.org/licenses/CC-BY-4.0', decorator.license
    assert_equal 'application/pdf', decorator.content_type
    assert_equal 'https://doi.org/10.10.10.10/test.1', decorator.doi
    project = document.projects.first
    person = document.creators.first
    assert_equal [{ :@type => 'Event', :@id => "http://localhost:3000/events/#{event.id}", :name => event.title }], decorator.subject_of
    assert_equal [{ :@type => ['Project','Organization'], :@id => "http://localhost:3000/projects/#{project.id}", :name => project.title }], decorator.producer
    assert_equal [{ :@type => 'Person', :@id => "http://localhost:3000/people/#{person.id}", :name => person.title }], decorator.all_creators
    assert_equal doi_log.created_at.iso8601, decorator.date_published
    assert_equal [ { '@type' => 'ScholarlyArticle', '@id' => "http://localhost:3000/publications/#{publication.id}", 'name' => publication.title } ],
                      decorator.publications
    

    properties = decorator.attributes.collect(&:property).collect(&:to_s).sort
    assert_equal %w[@id citation contributor creator dateCreated dateModified datePublished description encodingFormat identifier image isBasedOn isPartOf keywords license name producer subjectOf url version], properties
  end

  test 'CreativeWork uses the last published version for datePublished' do
    publication = FactoryBot.create(:publication, policy: FactoryBot.create(:public_policy))
    sop = FactoryBot.create(:sop, license: 'CC-BY-4.0', creators: [FactoryBot.create(:person)],
                                  doi: '10.10.10.10/test.1', publications: [publication])
    doi_log = travel_to(Time.now + 1.day) do
      AssetDoiLog.create!(asset: sop, doi: '10.10.10.10/test.1', asset_version: sop.version,
                          action: AssetDoiLog::MINT, user: sop.contributor.user)
    end
    sop.latest_version.update_column(:doi, '10.10.10.10/test.1')
    disable_authorization_checks do
      sop.save_as_new_version
      sop.update(description: 'version 2 description', title: 'version 2 title')
    end
    assert_equal 2, sop.versions.count
    assert_nil sop.latest_version.doi
    decorator = Seek::BioSchema::ResourceDecorators::CreativeWork.new(sop)
    assert_equal doi_log.created_at.iso8601, decorator.date_published

    decorator = Seek::BioSchema::ResourceDecorators::CreativeWork.new(sop.latest_version)
    assert_nil decorator.date_published
  end

  test 'CreativeWork contributor is nil when resource has no contributor' do
    document = FactoryBot.create(:document)
    document.update_column(:contributor_id, nil)
    decorator = Seek::BioSchema::ResourceDecorators::CreativeWork.new(document)
    assert_nil decorator.contributor
  end

  test 'Dataset pads or truncates description' do
    df = FactoryBot.create(:data_file, description:'')
    assert_equal 'Description not specified.........................', Seek::BioSchema::ResourceDecorators::DataFile.new(df).description
    df = FactoryBot.create(:data_file, description:'fish')
    assert_equal 'fish..............................................', Seek::BioSchema::ResourceDecorators::DataFile.new(df).description
    df = FactoryBot.create(:data_file, description:'m'*100)
    assert_equal 'm'*100, Seek::BioSchema::ResourceDecorators::DataFile.new(df).description
    df = FactoryBot.create(:data_file, description:'m'*10000)
    assert_equal 4999, Seek::BioSchema::ResourceDecorators::DataFile.new(df).description.length
    assert_equal 'm'*4996 + '...', Seek::BioSchema::ResourceDecorators::DataFile.new(df).description
  end
  test 'Workflow formal parameters' do
    workflow = FactoryBot.build(:workflow, title: 'My workflow')
    workflow.internals = {
      inputs: [
        { id: '#main/labelled', name: 'A label', description: 'Some text', type: [{ type: 'string' }] },
        { id: '#main/optional', type: [{ type: 'null' }, { type: 'int' }] },
        { id: '#main/files', type: [{ type: 'array', items: [{ type: 'File' }] }] },
        { id: '#main/choice', type: [{ type: 'File' }, { type: 'Directory' }] },
        { id: '#main/enum', type: [{ type: 'enum', symbols: %w[a b] }] },
        { id: 'record', type: [{ type: 'record', fields: [{ type: 'string' }] }] },
        { id: '#main/unknown', type: [{ type: 'MyCustomType' }] },
        { id: '#main/untyped' }
      ],
      outputs: [
        { id: '#main/out', type: [{ type: 'Any' }] }
      ]
    }
    decorator = Seek::BioSchema::ResourceDecorators::Workflow.new(workflow)

    inputs = decorator.inputs.index_by { |i| i[:name] }
    assert_equal ['A label', 'optional', 'files', 'choice', 'enum', 'record', 'unknown', 'untyped'], inputs.keys
    assert_equal 'Text', inputs['A label'][:additionalType]
    assert_equal 'Some text', inputs['A label'][:description]
    refute inputs['optional'].key?(:description)
    assert_equal 'Integer', inputs['optional'][:additionalType]
    assert_equal 'File', inputs['files'][:additionalType]
    assert_equal %w[File Dataset], inputs['choice'][:additionalType]
    assert_equal 'Text', inputs['enum'][:additionalType]
    assert_equal 'PropertyValue', inputs['record'][:additionalType]
    refute inputs['unknown'].key?(:additionalType)
    refute inputs['untyped'].key?(:additionalType)
    assert_equal '#my_workflow-inputs-%23main/optional', inputs['optional'][:'@id']

    output = decorator.outputs.first
    assert_equal 'out', output[:name]
    assert_equal 'DataType', output[:additionalType]
  end

  test 'Workflow formal parameters described by CWL docs given as a list' do
    cwl = <<~CWL
      cwlVersion: v1.2
      class: Workflow
      inputs:
        reads:
          type: File
          doc: [Sequencing reads, in FASTQ format]
      outputs:
        report:
          type: File
          outputSource: reads
          doc: [Summary report]
      steps: []
    CWL
    metadata = {}
    Seek::WorkflowExtractors::CWL.new(StringIO.new(cwl)).send(:parse_metadata, metadata, cwl)
    workflow = FactoryBot.build(:workflow, title: 'My workflow')
    workflow.internals = metadata[:internals]
    decorator = Seek::BioSchema::ResourceDecorators::Workflow.new(workflow)

    assert_equal "Sequencing reads\nin FASTQ format", decorator.inputs.first[:description]
    assert_equal 'Summary report', decorator.outputs.first[:description]
  end

  test 'Workflow formal parameters from internals set with shorthand types and list docs' do
    workflow = FactoryBot.build(:workflow, title: 'My workflow')
    workflow.internals = {
      inputs: [
        { id: '#main/files', type: [{ type: 'File[]' }], description: %w[Some files] },
        { id: '#main/count', type: [{ type: 'int?' }], description: { '$include' => 'count.md' } }
      ],
      outputs: [
        { id: '#main/log', type: [{ type: 'stdout' }] }
      ]
    }
    decorator = Seek::BioSchema::ResourceDecorators::Workflow.new(workflow)
    inputs = decorator.inputs.index_by { |i| i[:name] }

    assert_equal 'File', inputs['files'][:additionalType]
    assert_equal "Some\nfiles", inputs['files'][:description]
    assert_equal 'Integer', inputs['count'][:additionalType]
    refute inputs['count'].key?(:description)
    assert_equal 'File', decorator.outputs.first[:additionalType]
  end
end
