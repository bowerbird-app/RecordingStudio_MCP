# frozen_string_literal: true

class AddErrorDetailsToMcpUsageLogs < ActiveRecord::Migration[8.1]
  def change
    change_table :recording_studio_mcp_usage_logs, bulk: true do |t|
      t.string :error_code
      t.string :error_class
      t.string :error_message
      t.string :api_key
    end

    add_index :recording_studio_mcp_usage_logs, %i[failed occurred_at],
              name: "index_rs_mcp_usage_logs_on_failed_and_time"
    add_index :recording_studio_mcp_usage_logs, %i[failed subject_name occurred_at],
              name: "index_rs_mcp_usage_logs_on_failed_tool_and_time"
    add_index :recording_studio_mcp_usage_logs, %i[failed api_key occurred_at],
              name: "index_rs_mcp_usage_logs_on_failed_api_key_and_time"
    add_index :recording_studio_mcp_usage_logs, %i[error_code occurred_at],
              name: "index_rs_mcp_usage_logs_on_error_code_and_time"
  end
end
