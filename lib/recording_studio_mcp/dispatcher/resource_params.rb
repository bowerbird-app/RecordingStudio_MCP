# frozen_string_literal: true

module RecordingStudioMcp
  class Dispatcher
    private

    def resource_param_keys(recordable_type, operation_name)
      (
        %w[id parent_id q limit sort order filter include pagination_token] +
        lookup_input_keys(recordable_type, operation_name)
      ).uniq
    end

    def lookup_input_keys(recordable_type, operation_name)
      return [] if operation_name.blank?

      SchemaFromContract.contract_for(
        resource_lookup(recordable_type, operation_name),
        type: recordable_type
      ).keys
    end
  end
end
