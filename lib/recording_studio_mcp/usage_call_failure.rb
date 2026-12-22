# frozen_string_literal: true

module RecordingStudioMcp
  module UsageCallFailure
    private

    def error_fields(payload)
      return { error_code: nil, error_class: nil, error_message: nil } unless failed?

      {
        error_code: error_code,
        error_class: stored_error_class,
        error_message: stored_error_message(payload)
      }
    end

    def error_code
      return "rate_limit_exceeded" if rate_limited == true

      jsonrpc_code || http_failure_code || stream_failure_code || "tool_error"
    end

    def jsonrpc_code
      error = response_error
      return error["code"].to_s if error.is_a?(Hash) && error["code"].present?
      return error if error.is_a?(String) && error.present?

      nil
    end

    def http_failure_code
      code = Rack::Utils.status_code(status)
      code.to_s if code >= 400
    end

    def stream_failure_code
      error = response_error
      return unless error.is_a?(Hash)

      code = error["code"].to_s
      code if %w[disconnected internal_error].include?(code)
    end

    def stored_error_class
      error_class.to_s.presence
    end

    def stored_error_message(payload)
      UsageScrub.message(raw_error_message, arguments: tool_arguments(payload))
    end

    def raw_error_message
      return captured_message if captured_message.present?

      error = response_error
      return error["message"] if error.is_a?(Hash) && error["message"].present?
      return error if error.is_a?(String)

      tool_error_text || http_failure_message
    end

    def tool_error_text
      result = response_body.is_a?(Hash) ? response_body["result"] : nil
      return unless result.is_a?(Hash) && result["isError"] == true

      content = Array(result["content"]).find { |part| part.is_a?(Hash) && part["text"].present? }
      content && content["text"]
    end

    def http_failure_message
      code = Rack::Utils.status_code(status)
      return unless code >= 400

      Rack::Utils::HTTP_STATUS_CODES[code] || code.to_s
    end

    def response_error
      response_body.is_a?(Hash) ? response_body["error"] : nil
    end

    def tool_arguments(payload)
      params = payload["params"]
      return unless params.is_a?(Hash)

      params["arguments"]
    end
  end
end
