# frozen_string_literal: true

require "test_helper"

class OperationsDiagnosticsTest < Minitest::Test
  def test_hours_and_limit_are_bounded
    operations = RecordingStudioMcp::Api::Operations

    assert_equal 24, operations.hours_window(nil)
    assert_equal 24, operations.hours_window(0)
    assert_equal 12, operations.hours_window(12)
    assert_equal 168, operations.hours_window(400)
    assert_equal 20, operations.bounded_limit(nil)
    assert_equal 20, operations.bounded_limit(-1)
    assert_equal 5, operations.bounded_limit(5)
    assert_equal 100, operations.bounded_limit(500)
  end

  def test_invalid_since_falls_back_to_the_default_window
    operations = RecordingStudioMcp::Api::Operations
    fallback = operations.parse_since("not-a-time")

    assert_in_delta 24.hours.ago.to_f, fallback.to_f, 2
  end

  def test_handlers_deny_without_admin_view
    context = Struct.new(:params).new({})
    RecordingStudioMcp::Api::Access.stub(:can_view?, false) do
      error = assert_raises(RecordingStudioApi::AuthorizationError) do
        RecordingStudioMcp::Api::Operations::ErrorSummary.call(context)
      end
      assert_equal "You need view access to do this.", error.message
    end
  end

  def test_latency_rows_are_empty_without_the_usage_table
    skip unless RecordingStudioMcp.const_defined?(:UsageLog, false)

    RecordingStudioMcp::UsageLog.stub(:table_available?, false) do
      assert_equal [], RecordingStudioMcp::Metrics::Latency.rows
    end
  end
end
