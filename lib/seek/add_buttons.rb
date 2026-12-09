module Seek
  # defines what can be added to a particular item, and the params used
  class AddButtons
    DEFINITIONS = {
      'Project' => [
        [Investigation, 'investigation[project_ids][]'],
        [Collection, 'collection[project_ids][]'],
        [DataFile, 'data_file[project_ids][]'],
        [Document, 'document[project_ids][]'],
        [Event, 'event[project_ids][]'],
        [FileTemplate, 'file_template[project_ids][]'],
        [Model, 'model[project_ids][]'],
        [Placeholder, 'placeholder[project_ids][]'],
        [Presentation, 'presentation[project_ids][]'],
        [Publication, 'publication[project_ids][]'],
        [Sample, 'sample[project_ids][]'],
        [SampleType, 'sample_type[project_ids][]'],
        [Sop, 'sop[project_ids][]'],
        [Strain, 'strain[project_ids][]'],
        [Template, 'template[project_ids][]'],
        [Workflow, 'workflow[project_ids][]']
      ],
      'Investigation' => [[Study, 'study[investigation_id]']],
      'Study' => [[Assay, 'assay[study_id]'],
                  [ObservationUnit, 'observation_unit[study_id]']],
      'Modelling Analysis' => [[DataFile, 'data_file[assay_assets_attributes[][assay_id]]'],
                               [Document, 'document[assay_assets_attributes[][assay_id]]'],
                               [Sop, 'sop[assay_assets_attributes[][assay_id]]'],
                               [Model, 'model[assay_assets_attributes[][assay_id]]']],
      'Experimental Assay' => [[DataFile, 'data_file[assay_assets_attributes[][assay_id]]'],
                               [Document, 'document[assay_assets_attributes[][assay_id]]'],
                               [Sop, 'sop[assay_assets_attributes[][assay_id]]']],
      'Model' => [[Assay, 'assay[model_ids][]']],
      'Sop' => [[Assay, 'assay[sop_ids][]']],
      'Publication' => [[Event, 'event[publication_ids][]'],
                        [Investigation, 'investigation[publication_ids][]'],
                        [Study, 'study[publication_ids][]'],
                        [Assay, 'assay[publication_ids][]'],
                        [DataFile, 'data_file[publication_ids][]'],
                        [Model, 'model[publication_ids][]'],
                        [Presentation, 'presentation[publication_ids][]']],
      'Document' => [[Event, 'event[document_ids][]'],
                     [Assay, 'assay[document_ids][]']],
      'Presentation' => [[Event, 'event[presentation_ids][]']],
      'Event' => [[DataFile, 'data_file[event_ids][]'],
                  [Presentation, 'presentation[event_ids][]'],
                  [Document, 'document[event_ids][]']],
      'DataFile' => [[Assay, 'assay[data_files_attributes[][asset_id]]'],
                     [Event, 'event[data_file_ids][]']],
      'Workflow' => [[Document, 'document[workflow_ids][]'],
                     [Presentation, 'presentation[workflow_ids][]'],
                     [WorkflowRun, 'workflow_run[workflow_id]']]
    }.freeze

    def self.add_dropdown_for(item)
      DEFINITIONS.key?(resolve_key(item))
    end

    def self.add_for_item(item)
      DEFINITIONS[resolve_key(item)]
    end

    def self.resolve_key(item)
      if item.is_a?(Assay) # assay is special due to its different behaviour based on type
        item.assay_class.long_key
      else
        item.class.name
      end
    end
  end
end
