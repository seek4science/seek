module Seek
  # Normalises the types and docs of the inputs, outputs and steps stored in the metadata column of workflows and
  # their versions, including the copies held by git versions. Used by the seek:normalise_workflow_internals upgrade
  # task.
  class WorkflowInternalsNormaliser
    # @return [Integer] the number of records updated
    def self.run
      count = 0

      [Workflow, Workflow::Version].each do |klass|
        klass.where.not(metadata: nil).find_each do |record|
          next unless normalise(record)

          record.update_column(:metadata, record.metadata)
          count += 1
        end
      end

      Workflow::Git::Version.where(resource_type: 'Workflow').find_each do |git_version|
        next unless git_version.resource_attributes.key?('metadata') && normalise(git_version)

        git_version.update_column(:resource_attributes, git_version.resource_attributes)
        count += 1
      end

      count
    end

    # Normalises the record's internals in memory.
    # @return [Boolean] whether they were changed
    def self.normalise(record)
      return false if record.metadata.blank?

      internals = JSON.parse(record.metadata)
      normalised = Seek::WorkflowExtractors::CWLNormalisation.normalise_internals(internals)
      return false if normalised == internals

      record.internals = normalised
      true
    rescue JSON::ParserError
      false
    end
  end
end
