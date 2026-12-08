module WorkflowInternals
  class Port < Part
    attr_reader :workflow, :id, :name, :description, :format

    def initialize(workflow, id: nil, name: nil, description: nil, type: nil, format: nil)
      super(workflow, id: id)
      @name = name
      @description = Seek::WorkflowExtractors::CWLNormalisation.doc_text(description)
      @type = Seek::WorkflowExtractors::CWLNormalisation.normalise_type(type) unless type.nil?
      @format = format
    end

    def type
      @type&.reject { |t| null_type?(t) }
    end

    def optional?
      @type.present? && @type.any? { |t| null_type?(t) }
    end

    private

    def null_type?(type)
      type['type'] == 'null'
    end
  end
end
