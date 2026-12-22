# frozen_string_literal: true

module RecordingStudioMcp
  module Api
    module Operations
      ENDPOINTS = [
        {
          name: :mcp_error_summary,
          path: "mcp-error-summary",
          handler: ErrorSummary,
          fields: {
            hours: { type: :integer, required: false },
            api_key: { type: :string, required: false }
          }
        },
        {
          name: :mcp_failed_calls,
          path: "mcp-failed-calls",
          handler: FailedCalls,
          fields: {
            tool: { type: :string, required: false },
            method_name: { type: :string, required: false },
            api_key: { type: :string, required: false },
            error_code: { type: :string, required: false },
            since: { type: :string, required: false },
            limit: { type: :integer, required: false }
          }
        },
        {
          name: :mcp_failing_subscriptions,
          path: "mcp-failing-subscriptions",
          handler: FailingSubscriptions,
          fields: { limit: { type: :integer, required: false } }
        }
      ].freeze
    end
  end
end
