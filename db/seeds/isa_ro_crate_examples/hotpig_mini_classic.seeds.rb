# Example of a classic investigation, where the assay is a container: one study with extended
# metadata (including a nested value), one assay, one incoming sample, one outgoing data file and
# one SOP. Shaped after the HotPig dataset (behaviour of pigs under heat stress).
#
#   bundle exec rake db:seed:isa_ro_crate_examples:hotpig_mini_classic
#
# The first admin is the submitter of every item, the creator is an invented person, and everything
# is public. Does nothing if the investigation already exists.

investigation_title = 'HotPig mini: one item of each type'
admin = Person.admins.first

if Investigation.exists?(title: investigation_title)
  puts "Seeded already: investigation '#{investigation_title}'"
elsif admin.nil? || admin.user.nil?
  puts 'No admin account with a login found. Register the first user, then run this seed again.'
else
  attribute_type = ->(name) { SampleAttributeType.find_by!(title: name) }
  em_attribute = lambda do |name, type, pid: nil, linked: nil|
    ExtendedMetadataAttribute.new(title: name, sample_attribute_type: attribute_type.call(type), pid: pid,
                                  linked_extended_metadata_type: linked)
  end
  public_policy = -> { Policy.new(access_type: Policy::ACCESSIBLE) }

  study_description = 'Twenty-four crossbred male growing pigs were housed individually and video-monitored ' \
                      'continuously for 16 days in two replicates of 12 pigs. Room temperature was 22 °C for 7 ' \
                      'days, raised to 32 °C on the transition day, kept at 32 °C for 7 days and lowered back to ' \
                      '22 °C on the final day. The aim was to understand how pigs adapt to heat waves.'
  detection_text = 'Pens were filmed continuously day and night (colour and infrared). A YOLOv11 model ' \
                   '(Ultralytics, open source) fine-tuned on 813 manually annotated frames (1842 bounding boxes) ' \
                   'detected postures (lying, seated, standing, willingness to eat) and events (drinking, ' \
                   'curiosity, snout contact) at 150 frames per minute. Per minute, frames per posture and event ' \
                   'were counted and indicators derived: eat and drink = at least 5 frames, mate = at least 5 ' \
                   'cuddling frames, idle = more than 145 lying frames.'
  # Invented numbers in the shape of the per-minute table of the dataset.
  csv_content = <<~CSV
    minute;lying;seated;standing;eating;drinking
    2024-05-13T08:00;150;0;0;0;0
    2024-05-13T08:01;122;10;18;0;0
    2024-05-13T08:02;0;4;146;31;0
    2024-05-13T08:03;0;0;150;88;6
  CSV
  sample_attribute_names = ['Name', 'age', 'body weight', 'breed', 'count', 'description', 'endDate', 'genus',
                            'observation level', 'organism', 'preprocessing', 'sex', 'species', 'startDate',
                            'subspecies', 'thermal condition', 'type']

  investigation = study = assay = nil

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

        sample_type = SampleType.find_by(title: 'HotPig sample')
        unless sample_type
          sample_type = SampleType.new(title: 'HotPig sample', projects: [project], contributor: admin,
                                       policy: public_policy.call)
          sample_attribute_names.each_with_index do |name, i|
            sample_type.sample_attributes << SampleAttribute.new(
              title: name, sample_attribute_type: attribute_type.call('String'), is_title: i.zero?,
              required: i.zero?, pos: i + 1
            )
          end
          sample_type.save!
        end
        sample = Sample.new(sample_type: sample_type, projects: [project], contributor: admin, creators: [creator],
                            policy: public_policy.call)
        sample.set_attribute_value('Name', 'P1_TN')
        sample.set_attribute_value('thermal condition', 'thermoneutrality (TN)')
        sample.save!

        data_file = DataFile.new(title: 'P1.csv',
                                 description: 'Per-minute posture and event counts of pig P1 (example rows).',
                                 projects: [project], contributor: admin, creators: [creator],
                                 policy: public_policy.call)
        data_file.content_blob = ContentBlob.new(data: csv_content, original_filename: 'P1.csv',
                                                 content_type: 'text/csv')
        data_file.save!

        sop = Sop.new(title: 'Video behaviour detection', description: detection_text, projects: [project],
                      contributor: admin, creators: [creator], policy: public_policy.call)
        sop.content_blob = ContentBlob.new(data: "Protocol: Video behaviour detection\n\n#{detection_text}\n",
                                           original_filename: 'video-behaviour-detection.txt',
                                           content_type: 'text/plain')
        sop.save!

        investigation = Investigation.create!(
          title: investigation_title,
          description: 'Reduced example after the HotPig dataset (behaviour of pigs under heat stress), showing ' \
                       'the ISA RO-Crate export of a classic investigation.',
          contributor: admin, projects: [project], creators: [creator], policy: public_policy.call
        )
        study = Study.create!(
          title: '2024 growing pigs under thermoneutrality and heat stress', description: study_description,
          contributor: admin, investigation: investigation, creators: [creator], policy: public_policy.call,
          extended_metadata: ExtendedMetadata.new(
            extended_metadata_type: study_type,
            data: { 'experimental design' => 'Two replicates of 12 pigs, each pig its own control: ' \
                                             '7 days at thermoneutrality followed by 7 days of heat stress.',
                    'number of animals' => 24,
                    'thermoneutral temperature (degree Celsius)' => 22.0,
                    'heat stress temperature (degree Celsius)' => 32.0,
                    'start date' => '2024-05-13',
                    'duration (days)' => 16,
                    'housing' => 'individual pens, video-monitored day and night',
                    'facility' => { 'facility name' => 'INRAE experimental pig facility', 'country' => 'France' } }
          )
        )
        assay = Assay.create!(
          title: 'Video behaviour monitoring and feed intake',
          description: 'Per-minute postures, events and feed intake of 24 pigs over 16 days, derived from ' \
                       'continuous video with a fine-tuned YOLOv11 model and from automatic feeders.',
          contributor: admin, study: study, creators: [creator], policy: public_policy.call,
          assay_class: AssayClass.experimental,
          assay_type_uri: 'http://jermontology.org/ontology/JERMOntology#Experimental_assay_type',
          technology_type_uri: 'http://jermontology.org/ontology/JERMOntology#Technology_type'
        )
        AssayAsset.create!(assay: assay, asset: sample, direction: AssayAsset::Direction::INCOMING)
        AssayAsset.create!(assay: assay, asset: data_file, direction: AssayAsset::Direction::OUTGOING)
        AssayAsset.create!(assay: assay, asset: sop)
      end
    end
  end

  host = Seek::Config.site_base_host
  puts "Seeded investigation '#{investigation_title}' (submitter #{admin.name}, creator Alex Example):"
  puts "  investigation      #{host}/investigations/#{investigation.id}"
  puts "  study              #{host}/studies/#{study.id}"
  puts "  assay              #{host}/assays/#{assay.id}"
  puts "  RO-Crate metadata  #{host}/investigations/#{investigation.id}/ro_crate_metadata"
  puts "  RO-Crate zip       #{host}/investigations/#{investigation.id}/ro_crate"
end
