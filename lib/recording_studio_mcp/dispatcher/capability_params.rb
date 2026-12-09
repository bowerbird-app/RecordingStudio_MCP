# frozen_string_literal: true

module RecordingStudioMcp
  class Dispatcher
    private

    def capability_input_params(args, action, recordable_type:, named_tool: false)
      reject_unknown_action_arguments!(recordable_type, args, action)
      apply_capability_contract(
        action,
        capability_raw_params(args, action, named_tool: named_tool, recordable_type: recordable_type),
        recordable_type: recordable_type
      )
    end

    def reject_unknown_action_arguments!(recordable_type, args, action)
      payload = stringify_keys(args).except(*ACTION_ARGUMENT_KEYS)
      reject_unknown_keys!(
        recordable_type,
        payload,
        capability_contract_keys(action, recordable_type: recordable_type)
      )
    end

    def capability_raw_params(args, action, named_tool:, recordable_type:)
      body = stringify_keys(args)
      nested = stringify_keys(body["params"]).except(*FINGERPRINT_EXCLUDED_KEYS)
      keys = capability_root_keys(action, named_tool: named_tool, recordable_type: recordable_type)
      raw = nested.merge(body.slice(*keys))
      raw.blank? ? {} : raw
    end

    def capability_root_keys(action, named_tool:, recordable_type:)
      keys = capability_contract_keys(action, recordable_type: recordable_type)
      named_tool ? keys : keys - %w[type action id]
    end

    def apply_capability_contract(action, raw, recordable_type:)
      raw = raw.except("parent_id", :parent_id) if server_action_parent?(action)
      normalized = raw.respond_to?(:deep_symbolize_keys) ? raw.deep_symbolize_keys : raw
      contract = request_contract_for(action, recordable_type: recordable_type)
      return normalized if contract.nil?

      result = contract.call(normalized)
      return result.value if result.success?

      raise_contract_failure!("Invalid input for #{invoked_tool_name}", contract, result)
    end

    def server_action_parent?(action)
      action.respond_to?(:server_parent?) && action.server_parent?
    end

    def request_contract_for(action, recordable_type: nil)
      return if action.nil?
      return action.request_input_contract(type: recordable_type) if action.respond_to?(:request_input_contract)
      return catalog.action_request_contract(action) if catalog.respond_to?(:action_request_contract)

      action.input_contract
    end

    def invoked_tool_name
      @tool_name.to_s.empty? ? "capability_action" : @tool_name.to_s
    end

    def capability_contract_keys(action, recordable_type:)
      SchemaFromContract.contract_for(action, type: recordable_type).keys
    end
  end
end
