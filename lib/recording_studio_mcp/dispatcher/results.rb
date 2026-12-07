# frozen_string_literal: true

require "did_you_mean"

module RecordingStudioMcp
  class Dispatcher
    private

    def render_handler_result(result)
      json = result.fetch(:json)
      status = result.fetch(:status, :ok)
      return success_result(json) if SUCCESS_STATUS_RANGE.cover?(Rack::Utils.status_code(status))

      error_result(handler_error_message(json))
    end

    def handler_error_message(json)
      payload = stringify_payload(json)
      hash_error_message(payload) || (payload.is_a?(Hash) ? JSON.generate(payload) : payload.to_s)
    end

    def hash_error_message(payload)
      return unless payload.is_a?(Hash)

      message = payload.dig("error", "message") || payload["message"]
      return message if message.present?
      return payload["error"] if payload["error"].is_a?(String)

      nil
    end

    def progress_reporter
      request_context&.progress_reporter
    end

    def api_key
      catalog.api
    end

    def api_version
      RecordingStudioApi.default_api_version(api: api_key)
    end

    def argument_object?(value)
      value.nil? || value.is_a?(Hash) || parameter_object?(value)
    end

    def parameter_object?(value)
      value.respond_to?(:to_unsafe_h) && !value.is_a?(String)
    end

    def validate_index_arguments!(args)
      reject_filter!(args["filter"])
      reject_limit!(args["limit"])
    end

    def reject_filter!(filter)
      return if filter.blank?
      raise RecordingStudioApi::InvalidActionInputError, "filter must be an object" unless argument_object?(filter)

      filter_pairs(filter).each do |key, value|
        next if filter_value?(value)

        raise RecordingStudioApi::InvalidActionInputError, "Invalid filter #{key}"
      end
    end

    def reject_limit!(limit)
      return if limit.blank? || numeric_limit?(limit)

      raise RecordingStudioApi::InvalidActionInputError, "limit must be a number"
    end

    def filter_pairs(filter)
      source = parameter_object?(filter) ? filter.to_unsafe_h : filter
      source.to_h
    end

    def filter_value?(value)
      value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
    end

    def numeric_limit?(limit)
      return true if limit.is_a?(Numeric)
      return false unless limit.is_a?(String)

      limit.match?(/\A-?\d+\z/)
    end

    def stringify_keys(value)
      return {} if value.blank?
      return value.to_unsafe_h.stringify_keys if value.respond_to?(:to_unsafe_h)
      return value.to_h.stringify_keys if value.respond_to?(:to_h)

      {}
    end

    def unknown_tool_message(name)
      suggestion = closest_tool_name(name)
      return "Unknown tool #{name}." if suggestion.blank?

      "Unknown tool #{name}. Did you mean #{suggestion}?"
    end

    def closest_tool_name(name)
      return if name.blank?

      DidYouMean::SpellChecker.new(dictionary: surface.tool_names).correct(name).first
    end

    def success_result(payload)
      json = PresentedTypes.apply(stringify_payload(payload), catalog)
      json = { "records" => json } if json.is_a?(Array)
      {
        content: [{ type: "text", text: JSON.generate(json) }],
        structuredContent: json,
        isError: false
      }
    end

    def stringify_payload(payload)
      JSON.parse(JSON.generate(payload))
    rescue JSON::GeneratorError, TypeError
      payload
    end

    def error_result(message, details: nil, **)
      message, = FileParams.redact([message.to_s, details], @call_arguments)
      message = ErrorText.with_support_ticket(message) unless support_ticket_tool?
      { content: [{ type: "text", text: message }], isError: true }
    end

    def support_ticket_tool?
      ErrorText.support_ticket_tool?(@tool_name, RecordingStudioMcp.configuration.tool(@tool_name.to_s))
    end
  end
end
