# frozen_string_literal: true

require "test_helper"

class UsageCallTest < Minitest::Test
  def setup
    @recorded = []
    RecordingStudioMcp::UsageRecorder.sink = ->(payload) { @recorded << payload }
  end

  def teardown
    RecordingStudioMcp::UsageRecorder.sink = nil
  end

  def test_tools_call_keeps_the_tool_name_and_drops_the_arguments
    payload = record(
      request_payload: {
        "method" => "tools/call",
        "params" => {
          "name" => "list",
          "arguments" => {
            "title" => "Secret title",
            "idempotency_key" => "replay-key",
            "fingerprint" => "abc123fingerprintdigest",
            "file" => {
              "download_url" => "https://files.example/secret-bearer",
              "file_id" => "file_1"
            }
          }
        }
      },
      response_body: { "result" => { "isError" => false } },
      status: 200,
      duration_ms: 12,
      rate_limited: false,
      api_client_id: "client-1",
      api_key: "public"
    )

    assert_equal(
      {
        method_name: "tools/call",
        subject_name: "list",
        status_code: 200,
        duration_ms: 12,
        rate_limited: false,
        failed: false,
        api_client_id: "client-1",
        api_key: "public",
        error_code: nil,
        error_class: nil,
        error_message: nil
      },
      payload
    )
    logged = @recorded.first.values.map(&:to_s).join
    refute_includes logged, "Secret title"
    refute_includes logged, "replay-key"
    refute_includes logged, "abc123fingerprintdigest"
    refute_includes logged, "fingerprint"
    refute_includes logged, "https://files.example/secret-bearer"
    refute_includes logged, "download_url"
  end

  def test_skill_uri_is_stored_as_the_skill_name
    payload = attributes(
      request_payload: { "method" => "skills/get", "params" => { "uri" => "skill://desk-notes/SKILL.md" } },
      response_body: { "result" => {} },
      status: :ok,
      duration_ms: 4,
      rate_limited: false,
      api_client_id: nil
    )

    assert_equal "desk-notes", payload.fetch(:subject_name)
    assert_equal 200, payload.fetch(:status_code)
  end

  def test_tool_error_and_rate_limit_count_as_failed
    tool_error = attributes(
      request_payload: { "method" => "tools/call", "params" => { "name" => "missing" } },
      response_body: { "result" => { "isError" => true } },
      status: 200,
      duration_ms: 3,
      rate_limited: false,
      api_client_id: nil
    )
    limited = attributes(
      request_payload: { "method" => "tools/list" },
      response_body: { "error" => { "code" => "rate_limit_exceeded" } },
      status: 429,
      duration_ms: 1,
      rate_limited: true,
      api_client_id: nil
    )

    assert tool_error.fetch(:failed)
    assert_equal "missing", tool_error.fetch(:subject_name)
    assert_equal "tool_error", tool_error.fetch(:error_code)
    assert limited.fetch(:failed)
    assert limited.fetch(:rate_limited)
    assert_equal "", limited.fetch(:subject_name)
    assert_equal "rate_limit_exceeded", limited.fetch(:error_code)
  end

  def test_failed_calls_store_scrubbed_error_details
    jsonrpc = attributes(
      request_payload: { "method" => "nope" },
      response_body: { "error" => { "code" => -32_601, "message" => "Method not found" } },
      status: 200,
      duration_ms: 2,
      rate_limited: false,
      api_client_id: nil,
      api_key: "operations"
    )
    http = attributes(
      request_payload: { "method" => "ping" },
      response_body: { "error" => "unauthorized" },
      status: 401,
      duration_ms: 1,
      rate_limited: false,
      api_client_id: nil,
      api_key: "public"
    )
    unexpected = attributes(
      request_payload: {
        "method" => "tools/call",
        "params" => { "name" => "list", "arguments" => { "title" => "Secret title" } }
      },
      response_body: { "result" => { "isError" => true, "content" => [{ "text" => "Internal error" }] } },
      status: 200,
      duration_ms: 8,
      rate_limited: false,
      api_client_id: "client-9",
      api_key: "public",
      error_class: "RuntimeError",
      captured_message: "boom Secret title Bearer rsoauth_at_secretvalue token=abc"
    )

    assert_equal "-32601", jsonrpc.fetch(:error_code)
    assert_equal "Method not found", jsonrpc.fetch(:error_message)
    assert_equal "operations", jsonrpc.fetch(:api_key)
    assert_equal "unauthorized", http.fetch(:error_code)
    assert_equal "401", http.fetch(:status_code).to_s
    assert_equal "tool_error", unexpected.fetch(:error_code)
    assert_equal "RuntimeError", unexpected.fetch(:error_class)
    refute_includes unexpected.fetch(:error_message), "Secret title"
    refute_includes unexpected.fetch(:error_message), "rsoauth_at_secretvalue"
    refute_includes unexpected.fetch(:error_message), "Bearer"
    refute_includes unexpected.fetch(:error_message), "token=abc"
  end

  def test_disconnected_stream_records_the_stream_failure_code
    payload = attributes(
      request_payload: { "method" => "tools/call", "params" => { "name" => "demo_progress" } },
      response_body: { "error" => { "code" => "disconnected" } },
      status: 200,
      duration_ms: 40,
      rate_limited: false,
      api_client_id: "client-2",
      api_key: "public"
    )

    assert_equal "disconnected", payload.fetch(:error_code)
  end

  def test_a_failed_write_does_not_raise
    warnings = []
    logger = Object.new
    logger.define_singleton_method(:warn) { |message| warnings << message }
    RecordingStudioMcp::UsageRecorder.sink = ->(_payload) { raise "disk full" }

    result = Rails.stub(:logger, logger) do
      record(
        request_payload: { "method" => "ping" },
        response_body: {},
        status: 200,
        duration_ms: 1,
        rate_limited: false,
        api_client_id: nil
      )
    end

    assert_nil result
    assert_match(/disk full/, warnings.join)
  end

  def test_blank_method_and_a_long_subject_are_bounded
    payload = attributes(
      request_payload: { "method" => " " },
      response_body: {},
      status: 200,
      duration_ms: 1,
      rate_limited: false,
      api_client_id: nil
    )

    assert_equal "unknown", payload.fetch(:method_name)
    assert_equal "", payload.fetch(:subject_name)
  end

  def test_listen_subject_is_listen
    payload = attributes(
      request_payload: { "method" => "subscriptions/listen", "params" => {} },
      response_body: {},
      status: 200,
      duration_ms: 9,
      rate_limited: false,
      api_client_id: nil
    )

    assert_equal "listen", payload.fetch(:subject_name)
  end

  def test_a_resource_uri_that_is_not_a_skill_is_stored_as_given
    uri = "https://example.test/notes"
    payload = attributes(
      request_payload: { "method" => "resources/read", "params" => { "uri" => uri } },
      response_body: { "result" => {} },
      status: 200,
      duration_ms: 1,
      rate_limited: false,
      api_client_id: nil
    )

    assert_equal uri, payload.fetch(:subject_name)
  end

  def test_disconnected_stream_outcome_is_failed_without_storing_payloads
    payload = attributes(
      request_payload: { "method" => "tools/call", "params" => { "name" => "demo_progress" } },
      response_body: { "error" => { "code" => "disconnected" } },
      status: 200,
      duration_ms: 40,
      rate_limited: false,
      api_client_id: "client-2"
    )

    assert payload.fetch(:failed)
    assert_equal "demo_progress", payload.fetch(:subject_name)
    assert_equal 200, payload.fetch(:status_code)
  end

  def test_a_tool_name_is_truncated
    payload = attributes(
      request_payload: { "method" => "tools/call", "params" => { "name" => "n" * 300 } },
      response_body: {},
      status: 200,
      duration_ms: 1,
      rate_limited: false,
      api_client_id: nil
    )

    assert_equal 255, payload.fetch(:subject_name).length
  end

  private

  def attributes(**keywords)
    RecordingStudioMcp::UsageCall.new(**call_keywords(keywords)).attributes
  end

  def record(**keywords)
    RecordingStudioMcp::UsageRecorder.record!(RecordingStudioMcp::UsageCall.new(**call_keywords(keywords)))
  end

  def call_keywords(keywords)
    { api_key: nil, error_class: nil, captured_message: nil }.merge(keywords)
  end
end
