# frozen_string_literal: true

module McpToolErrorText
  SUPPORT_TICKET_PROMPT = "Send a support ticket about this problem?"

  def mcp_tool_error_text(message)
    text = message.to_s
    return text if text.rstrip.end_with?(SUPPORT_TICKET_PROMPT)

    spacer = text.match?(/[[:space:]]\z/) ? "" : " "
    "#{text}#{spacer}#{SUPPORT_TICKET_PROMPT}"
  end
end
