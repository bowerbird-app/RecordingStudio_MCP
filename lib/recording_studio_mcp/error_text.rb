# frozen_string_literal: true

module RecordingStudioMcp
  module ErrorText
    SENTENCE = "Send a support ticket about this problem?"

    module_function

    def with_support_ticket(message)
      text = message.to_s
      return text if text.rstrip.end_with?(SENTENCE)

      spacer = text.match?(/[[:space:]]\z/) ? "" : " "
      "#{text}#{spacer}#{SENTENCE}"
    end
  end
end
