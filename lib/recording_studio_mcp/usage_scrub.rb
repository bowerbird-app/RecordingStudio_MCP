# frozen_string_literal: true

module RecordingStudioMcp
  module UsageScrub
    LIMIT = 255
    REDACTED = "[filtered]"
    BEARER = /Bearer\s+\S+/i
    OAUTH_TOKEN = /rsoauth_[a-z]+_[A-Za-z0-9._-]+/i
    ASSIGNMENT = /
      (?:access_token|refresh_token|client_secret|callback_secret|signing_key|
         api_secret|password|secret|token|authorization)
      \s*[=:]\s*\S+
    /ix
    EMAIL = /\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b/i
    URL_USERINFO = %r{://[^/\s]+:[^/\s]+@}

    module_function

    def message(text, arguments: nil)
      cleaned = text.to_s
      cleaned = redact_arguments(cleaned, arguments)
      cleaned = cleaned.gsub(BEARER, REDACTED)
      cleaned = cleaned.gsub(OAUTH_TOKEN, REDACTED)
      cleaned = cleaned.gsub(ASSIGNMENT, REDACTED)
      cleaned = cleaned.gsub(EMAIL, REDACTED)
      cleaned = cleaned.gsub(URL_USERINFO, "://#{REDACTED}@")
      cleaned = cleaned.gsub(FileParams::REDACTED, REDACTED)
      cleaned.truncate(LIMIT)
    end

    def redact_arguments(text, arguments)
      values = argument_values(arguments)
      values.reduce(text) do |current, value|
        next current if value.length < 4

        current.gsub(value, REDACTED)
      end
    end

    def argument_values(arguments)
      found = []
      collect_argument_values(arguments, found)
      found.uniq.sort_by { |value| -value.length }
    end

    def collect_argument_values(value, found)
      case value
      when Hash
        value.each_value { |entry| collect_argument_values(entry, found) }
      when Array
        value.each { |entry| collect_argument_values(entry, found) }
      else
        store_argument_value(value, found)
      end
    end

    def store_argument_value(value, found)
      found << value if value.is_a?(String) && value.present?
      found << value.to_s if value.is_a?(Numeric)
    end
    private_class_method :redact_arguments, :argument_values, :collect_argument_values, :store_argument_value
  end
end
