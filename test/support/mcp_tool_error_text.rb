# frozen_string_literal: true

module McpToolErrorText
  def mcp_tool_error_text(message)
    RecordingStudioMcp::ErrorText.with_support_ticket(message)
  end
end
