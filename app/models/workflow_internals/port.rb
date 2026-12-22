module WorkflowInternals
  class Port < Part
    attr_reader :workflow, :id, :name, :description, :format

    def initialize(workflow, id: nil, name: nil, description: nil, type: nil, format: nil)
      super(workflow, id: id)
      @name = name
      @description = description
      @type = type
      @format = format
    end

    def type
      if @type.is_a?(Array)
        @type.reject { |t| null_type?(t) }
      else
        @type
      end
    end

    def optional?
      @type.is_a?(Array) && @type.any? { |t| null_type?(t) }
    end

    private

    def null_type?(type)
      type == 'null' || (type.is_a?(Hash) && type['type'] == 'null')
    end
  end
end
