# frozen_string_literal: true

module RecordingStudioMcp
  module Metrics
    OVER_TIME_DESCRIPTION = "Sum of MCP request counts by day from daily usage rollups."
    FAILED_OVER_TIME_DESCRIPTION = "Sum of failed MCP request counts by day from daily usage rollups."
    BY_TOOL_DESCRIPTION = "Sum of tools/call counts by tool name from daily usage rollups."
    FAILED_BY_TOOL_DESCRIPTION = "Sum of failed tools/call counts by tool name from daily usage rollups."
    BY_METHOD_DESCRIPTION = "Sum of MCP request counts by JSON-RPC method from daily usage rollups."
    RATE_LIMITED_DESCRIPTION = "Sum of rate-limited MCP request counts from daily usage rollups."
    LATENCY_DESCRIPTION = "p95 and max tools/call duration in milliseconds by tool from the last 24 hours."
    FAILING_DESCRIPTION = "Count of active, unexpired event subscriptions whose last callback failed " \
                          "(failure_count greater than 0). They turn inactive after 5 failures in a row."
  end
end
