# frozen_string_literal: true

module RecordingStudioMcp
  module ErrorText
    SENTENCE = "Send a support ticket about this problem?"
    TOOL_COPY = /support[_\s-]?ticket/i
    ENDING_PUNCTUATION = /[.!?]\z/

    module_function

    def with_support_ticket(message)
      text = message.to_s
      return text if text.rstrip.end_with?(SENTENCE)

      text = text.rstrip
      text = "#{text}." unless text.empty? || text.match?(ENDING_PUNCTUATION)
      "#{text} #{SENTENCE}".lstrip
    end

    def support_ticket_tool?(name, registration = nil)
      haystack = [name]
      if registration
        haystack.push(registration.name, registration.title, registration.description, registration.output)
      end
      haystack.compact.any? { |part| part.to_s.match?(TOOL_COPY) }
    end
  end
end
