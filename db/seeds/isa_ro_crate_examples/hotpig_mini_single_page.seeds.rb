# Example of an ISA-JSON compliant ("single page") investigation, where the chain from animal to
# data file is recorded: one study with a source and a sample step, one assay stream with one assay
# step, and one row through the chain (pig P1 -> observation period P1_TN -> P1.csv). Investigation,
# study and assay stream each carry extended metadata. Shaped after the HotPig dataset (behaviour of
# pigs under heat stress).
#
#   bundle exec rake db:seed:isa_ro_crate_examples:hotpig_mini_single_page
#
# The first admin is the submitter of every item, the creator is an invented person, and everything
# is public. Switches on the ISA-JSON compliance setting if it is off. Does nothing if the
# investigation already exists.

investigation_title = 'HotPig mini (single page)'
admin = Person.admins.first

if Investigation.exists?(title: investigation_title)
  puts "Seeded already: investigation '#{investigation_title}'"
elsif admin.nil? || admin.user.nil?
  puts 'No admin account with a login found. Register the first user, then run this seed again.'
else
  attribute_type = ->(name) { SampleAttributeType.find_by!(title: name) }
  isa_tag = ->(name) { ISATag.find_by!(title: name) }
  em_attribute = lambda do |name, type, pid: nil, linked: nil|
    ExtendedMetadataAttribute.new(title: name, sample_attribute_type: attribute_type.call(type), pid: pid,
                                  linked_extended_metadata_type: linked)
  end
  public_policy = -> { Policy.new(access_type: Policy::ACCESSIBLE) }

  study_description = 'Twenty-four crossbred male growing pigs were housed individually and video-monitored ' \
                      'continuously for 16 days in two replicates of 12 pigs. Room temperature was 22 °C for 7 ' \
                      'days, raised to 32 °C on the transition day, kept at 32 °C for 7 days and lowered back to ' \
                      '22 °C on the final day. The aim was to understand how pigs adapt to heat waves.'
  design_text = 'Two replicates of 12 pigs, each pig its own control: 7 days at thermoneutrality followed by ' \
                '7 days of heat stress.'
  detection_text = 'Pens were filmed continuously day and night (colour and infrared). A YOLOv11 model ' \
                   '(Ultralytics, open source) fine-tuned on 813 manually annotated frames (1842 bounding boxes) ' \
                   'detected postures (lying, seated, standing, willingness to eat) and events (drinking, ' \
                   'curiosity, snout contact) at 150 frames per minute. Per minute, frames per posture and event ' \
                   'were counted and indicators derived: eat and drink = at least 5 frames, mate = at least 5 ' \
                   'cuddling frames, idle = more than 145 lying frames.'

  investigation = study = stream = step = nil

  unless Seek::Config.isa_json_compliance_enabled
    Seek::Config.isa_json_compliance_enabled = true
    puts 'The ISA-JSON compliance setting was off: switched on.'
  end

  ActiveRecord::Base.transaction do
    User.with_current_user(admin.user) do
      disable_authorization_checks do
        # The admin's first project, or a new one where the admin has none.
        project = admin.projects.first
        unless project
          institution = Institution.first || Institution.create!(title: 'Example Institute', country: 'DE')
          project = Project.create!(title: 'ISA RO-Crate examples',
                                    description: 'Example investigations for the ISA RO-Crate export.')
          admin.add_to_project_and_institution(project, institution)
          admin.save!
        end

        creator = Person.find_by(email: 'alex.example@example.org') ||
                  Person.create!(first_name: 'Alex', last_name: 'Example', email: 'alex.example@example.org')

        # ---- extended metadata types, one per ISA level ----
        facility_type = ExtendedMetadataType.find_by(title: 'HotPig study design: facility') ||
                        ExtendedMetadataType.create!(
                          title: 'HotPig study design: facility', supported_type: 'ExtendedMetadata',
                          extended_metadata_attributes: [
                            em_attribute.call('facility name', 'String'),
                            em_attribute.call('country', 'String', pid: 'https://schema.org/addressCountry')
                          ]
                        )
        study_type = ExtendedMetadataType.find_by(title: 'HotPig study design') ||
                     ExtendedMetadataType.create!(
                       title: 'HotPig study design', supported_type: 'Study',
                       extended_metadata_attributes: [
                         em_attribute.call('experimental design', 'Text', pid: 'http://purl.obolibrary.org/obo/OBI_0500000'),
                         em_attribute.call('number of animals', 'Integer', pid: 'http://purl.obolibrary.org/obo/NCIT_C25463'),
                         em_attribute.call('thermoneutral temperature (degree Celsius)', 'Real number'),
                         em_attribute.call('heat stress temperature (degree Celsius)', 'Real number'),
                         em_attribute.call('start date', 'Date', pid: 'https://schema.org/startDate'),
                         em_attribute.call('duration (days)', 'Integer'),
                         em_attribute.call('housing', 'String'),
                         em_attribute.call('facility', 'Linked Extended Metadata', linked: facility_type)
                       ]
                     )
        investigation_type = ExtendedMetadataType.find_by(title: 'HotPig example description') ||
                             ExtendedMetadataType.create!(
                               title: 'HotPig example description', supported_type: 'Investigation',
                               extended_metadata_attributes: [
                                 em_attribute.call('purpose', 'String'),
                                 em_attribute.call('source dataset', 'String')
                               ]
                             )
        assay_type = ExtendedMetadataType.find_by(title: 'HotPig video monitoring setup') ||
                     ExtendedMetadataType.create!(
                       title: 'HotPig video monitoring setup', supported_type: 'Assay',
                       extended_metadata_attributes: [
                         em_attribute.call('detection model', 'String'),
                         em_attribute.call('frames per minute', 'Integer'),
                         em_attribute.call('annotated training frames', 'Integer')
                       ]
                     )

        # ---- ISA templates, one per step of the chain ----
        template_group = 'HotPig single page'
        make_template = lambda do |name, level, order, attributes|
          template = Template.find_by(title: name, group: template_group)
          next template if template

          template = Template.new(title: name, level: level, group: template_group, group_order: order,
                                  version: '0.1.0', temporary_name: "#{order}_#{name}", repo_schema_id: 'none',
                                  organism: 'Sus scrofa', isa_config: 'isaconfig-default_v2015-07-02/studySample.xml',
                                  projects: [project], policy: public_policy.call, contributor: admin,
                                  description: "#{name} (HotPig single page example)")
          attributes.each_with_index do |attribute, i|
            template.template_attributes << TemplateAttribute.new(attribute.merge(pos: i + 1))
          end
          template.save!
          template
        end
        # One column of a template: title, attribute type, ISA tag; required unless stated otherwise.
        column = lambda do |name, type, tag, **options|
          { title: name, sample_attribute_type: attribute_type.call(type), isa_tag: isa_tag.call(tag),
            required: true }.merge(options)
        end
        source_template = make_template.call('HotPig animal', 'study source', 1, [
                                               column.call('Source Name', 'String', 'source', is_title: true),
                                               column.call('Organism', 'NCBI ID', 'source_characteristic',
                                                           description: 'NCBI taxon')
                                             ])
        sample_template = make_template.call('HotPig observation period', 'study sample', 2, [
                                               column.call('Input', 'Registered Sample List', 'input'),
                                               column.call('Thermal challenge protocol', 'Registered SOP', 'protocol'),
                                               column.call('Room temperature (degree Celsius)', 'Real number',
                                                           'parameter_value'),
                                               column.call('Sample Name', 'String', 'sample', is_title: true),
                                               column.call('Thermal condition', 'String', 'sample_characteristic')
                                             ])
        data_template = make_template.call('HotPig video behaviour detection', 'assay - data file', 3, [
                                             column.call('Input', 'Registered Sample List', 'input'),
                                             column.call('Detection protocol', 'Registered SOP', 'protocol'),
                                             column.call('Frames per minute', 'Integer', 'parameter_value'),
                                             column.call('File Name', 'String', 'data_file', is_title: true),
                                             column.call('File format', 'String', 'data_file_comment', required: false)
                                           ])

        # ---- one SOP per step ----
        make_sop = lambda do |name, text, filename|
          sop = Sop.new(title: name, description: text, projects: [project], contributor: admin,
                        creators: [creator], policy: public_policy.call)
          sop.content_blob = ContentBlob.new(data: "Protocol: #{name}\n\n#{text}\n", original_filename: filename,
                                             content_type: 'text/plain')
          sop.save!
          sop
        end
        challenge_sop = make_sop.call('Thermal challenge of growing pigs', design_text, 'thermal-challenge.txt')
        detection_sop = make_sop.call('Video behaviour detection (single page)', detection_text,
                                      'video-behaviour-detection.txt')

        investigation = Investigation.create!(
          title: investigation_title,
          description: 'Reduced example after the HotPig dataset (behaviour of pigs under heat stress), built as ' \
                       'an ISA-JSON compliant investigation: the chain from animal to data file is recorded.',
          projects: [project], contributor: admin, creators: [creator], policy: public_policy.call,
          is_isa_json_compliant: true,
          extended_metadata: ExtendedMetadata.new(
            extended_metadata_type: investigation_type,
            data: { 'purpose' => 'Show a recorded sample chain and extended metadata in the exports',
                    'source dataset' => 'HotPig: a behavioural dataset of pigs under heat stress' }
          )
        )

        # ---- study with a source and a sample step ----
        make_sample_type = lambda do |name, template, linked = nil|
          sample_type = SampleType.new(title: name, projects: [project], contributor: admin,
                                       policy: public_policy.call, isa_template: template)
          sample_type.create_sample_attributes_from_isa_template(template, linked)
          sample_type.save!
          sample_type
        end
        source_type = make_sample_type.call("#{investigation_title} - Source Sample Type", source_template)
        collection_type = make_sample_type.call("#{investigation_title} - Sample Collection Sample Type",
                                                sample_template, source_type)

        study = Study.create!(
          title: '2024 growing pigs under thermoneutrality and heat stress (single page)',
          description: study_description, investigation: investigation, contributor: admin, creators: [creator],
          policy: public_policy.call, sample_types: [source_type, collection_type], sops: [challenge_sop],
          extended_metadata: ExtendedMetadata.new(
            extended_metadata_type: study_type,
            data: { 'experimental design' => design_text,
                    'number of animals' => 24,
                    'thermoneutral temperature (degree Celsius)' => 22.0,
                    'heat stress temperature (degree Celsius)' => 32.0,
                    'start date' => '2024-05-13',
                    'duration (days)' => 16,
                    'housing' => 'individual pens, video-monitored day and night',
                    'facility' => { 'facility name' => 'INRAE experimental pig facility', 'country' => 'France' } }
          )
        )

        # ---- assay stream (carries the extended metadata) and one assay step ----
        stream = Assay.create!(
          title: 'Video behaviour monitoring and feed intake',
          description: 'Per-minute postures, events and feed intake of 24 pigs over 16 days, derived from ' \
                       'continuous video with a fine-tuned YOLOv11 model and from automatic feeders.',
          assay_class: AssayClass.assay_stream, study: study, contributor: admin, creators: [creator],
          policy: public_policy.call, position: 0,
          extended_metadata: ExtendedMetadata.new(
            extended_metadata_type: assay_type,
            data: { 'detection model' => 'YOLOv11 (Ultralytics), fine-tuned', 'frames per minute' => 150,
                    'annotated training frames' => 813 }
          )
        )
        data_type = make_sample_type.call("Video behaviour detection - 'Assay - Data File' Sample Type",
                                          data_template, collection_type)
        step = Assay.create!(
          title: 'Video behaviour detection', description: detection_text,
          assay_class: AssayClass.experimental, study: study, assay_stream: stream, sample_type: data_type,
          assay_type_uri: 'http://jermontology.org/ontology/JERMOntology#Experimental_assay_type',
          technology_type_uri: 'http://jermontology.org/ontology/JERMOntology#Technology_type',
          contributor: admin, creators: [creator], policy: public_policy.call, position: 0, sops: [detection_sop]
        )

        # ---- one row through the chain: pig P1 -> P1_TN -> P1.csv ----
        make_sample = lambda do |type, values|
          sample = Sample.new(sample_type: type, projects: [project], contributor: admin, creators: [creator],
                              policy: public_policy.call)
          values.each { |name, value| sample.set_attribute_value(name, value) }
          sample.save!
          sample
        end
        pig = make_sample.call(source_type, 'Source Name' => 'P1', 'Organism' => '9823')
        period = make_sample.call(collection_type,
                                  'Input' => [pig.id], 'Thermal challenge protocol' => challenge_sop.id,
                                  'Room temperature (degree Celsius)' => 22.0, 'Sample Name' => 'P1_TN',
                                  'Thermal condition' => 'thermoneutrality (TN)')
        make_sample.call(data_type, 'Input' => [period.id], 'Detection protocol' => detection_sop.id,
                                    'Frames per minute' => 150, 'File Name' => 'P1.csv', 'File format' => 'CSV')
      end
    end
  end

  host = Seek::Config.site_base_host
  puts "Seeded investigation '#{investigation_title}' (submitter #{admin.name}, creator Alex Example):"
  puts "  investigation      #{host}/investigations/#{investigation.id}"
  puts "  study              #{host}/studies/#{study.id}"
  puts "  assay stream       #{host}/assays/#{stream.id}"
  puts "  assay step         #{host}/assays/#{step.id}"
  puts "  single page        #{host}/single_pages/#{investigation.projects.first.id}"
  puts "  ISA-JSON           #{host}/investigations/#{investigation.id}/export_isa"
  puts "  RO-Crate metadata  #{host}/investigations/#{investigation.id}/ro_crate_metadata"
  puts "  RO-Crate zip       #{host}/investigations/#{investigation.id}/ro_crate"
end
