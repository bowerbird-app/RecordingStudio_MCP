# frozen_string_literal: true

require "test_helper"

class McpOperationsDiagnosticsTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers

  OPERATIONS_ROOT = "/recording_studio_api/apis/operations/v1"

  setup do
    @staff = create_user
    Current.actor = @staff
    _admin_root, @admin_recording = create_admin_root_recording
    @admin_root_access = grant_or_bootstrap_access!(
      recording: @admin_recording,
      actor: @staff,
      role: :admin
    )
    @workspace_member = create_user
    @workspace_root, @workspace_access = create_access_recording_for(user: @workspace_member)
    Current.actor = @staff

    @ops_client, = create_oauth_client(name: "Ops diagnostics #{SecureRandom.hex(4)}", api: "operations")
    @workspace_ops_client, = create_oauth_client(
      name: "Workspace ops diagnostics #{SecureRandom.hex(4)}",
      api: "operations"
    )
    @public_client, = create_oauth_client(name: "Public diagnostics #{SecureRandom.hex(4)}")
    @pkce = pkce_pair
    @staff_operations_token = issue_token(client: @ops_client, access_recording: @admin_root_access, api: "operations")
    @workspace_operations_token = issue_token(
      client: @workspace_ops_client,
      access_recording: @workspace_access,
      api: "operations",
      user: @workspace_member
    )
    @public_token = issue_token(
      client: @public_client,
      access_recording: @workspace_access,
      user: @workspace_member
    )
    Current.actor = nil
    RecordingStudioMcp::UsageLog.delete_all
    seed_failures!
  end

  teardown do
    Current.actor = nil if defined?(Current)
  end

  test "unauthenticated ops mcp 401 still points at ops metadata" do
    post named_mcp_path("operations"),
         params: { jsonrpc: "2.0", id: 1, method: "initialize" }.to_json,
         headers: json_headers

    assert_response :unauthorized
    www = response.headers["WWW-Authenticate"]
    assert_includes www, "/.well-known/oauth-protected-resource/recording_studio_mcp/apis/operations"
    log = RecordingStudioMcp::UsageLog.where(status_code: 401).order(:occurred_at).last
    assert_equal "operations", log.api_key
    assert_equal "unauthorized", log.error_code
  end

  test "ops authorize handshake lists and calls the diagnostic tools" do
    names = mcp(@staff_operations_token, "tools/list").dig("result", "tools").map { |tool| tool.fetch("name") }
    %w[mcp_error_summary mcp_failed_calls mcp_failing_subscriptions mcp_calls-latency_by_tool].each do |name|
      assert_includes names, name
    end

    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 1,
           method: "tools/call",
           params: { name: "missing_tool", arguments: { title: "Secret title" } }
         }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")
    assert_response :success

    summary = call_tool("mcp_error_summary", hours: 24)
    refute summary.fetch("isError"), summary.inspect
    groups = summary.dig("structuredContent", "groups")
    list_group = groups.find { |row| row.fetch("tool") == "list" }
    refute_nil list_group
    assert_equal "tool_error", list_group.fetch("error_code")
    assert_operator list_group.fetch("count"), :>=, 1

    failed = call_tool("mcp_failed_calls", tool: "missing_tool", api_key: "public", limit: 10)
    refute failed.fetch("isError"), failed.inspect
    calls = failed.dig("structuredContent", "calls")
    refute_empty calls
    row = calls.first
    assert_equal "missing_tool", row.fetch("subject_name")
    assert_equal "public", row.fetch("api_key")
    refute_includes row.fetch("error_message").to_s, "Secret title"
    refute_includes failed.to_s, "callback_secret"

    seeded = call_tool("mcp_failed_calls", tool: "list", api_key: "public", limit: 10)
    refute_includes seeded.to_s, "rsoauth_at_seededsecret"

    subscriptions = call_tool("mcp_failing_subscriptions")
    refute subscriptions.fetch("isError"), subscriptions.inspect
    listed = subscriptions.dig("structuredContent", "subscriptions")
    refute_empty listed
    refute_includes subscriptions.to_s, @failing_secret
    assert_equal 2, listed.first.fetch("failure_count")

    latency = call_tool("mcp_calls-latency_by_tool")
    refute latency.fetch("isError"), latency.inspect
    points = latency.dig("structuredContent", "data")
    list_latency = points.find { |entry| entry.fetch("key") == "list" }
    refute_nil list_latency
    assert_operator list_latency.fetch("p95"), :>=, 1
    assert_operator list_latency.fetch("max"), :>=, list_latency.fetch("p95")
  end

  test "public token cannot list or call operations diagnostic tools" do
    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "tools/list", params: {} }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")
    assert_response :success, response.body
    names = response.parsed_body.dig("result", "tools").map { |tool| tool.fetch("name") }
    %w[mcp_error_summary mcp_failed_calls mcp_failing_subscriptions mcp_calls-latency_by_tool].each do |name|
      refute_includes names, name
    end

    post named_mcp_path("operations"),
         params: { jsonrpc: "2.0", id: 1, method: "tools/list", params: {} }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")
    assert_response :unauthorized

    get "#{OPERATIONS_ROOT}/mcp-error-summary",
        headers: { "Authorization" => "Bearer #{@public_token}" },
        as: :json
    assert_includes [401, 403, 404], response.status
  end

  test "operations token without admin view is denied diagnostic tools" do
    post named_mcp_path("operations"),
         params: { jsonrpc: "2.0", id: 1, method: "tools/list", params: {} }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@workspace_operations_token}")
    assert_response :unauthorized

    get "#{OPERATIONS_ROOT}/mcp-failed-calls",
        headers: { "Authorization" => "Bearer #{@workspace_operations_token}" },
        as: :json
    assert_response :unauthorized

    with_denied_view do
      %w[mcp_error_summary mcp_failed_calls mcp_failing_subscriptions mcp_calls-latency_by_tool].each do |name|
        result = call_tool(name)
        assert result.fetch("isError"), result.inspect
      end
    end
  end

  test "http 5xx stores the status failure code" do
    setting = RecordingStudioApi::ApiSetting.find_or_create_by!(key: "api")
    setting.update!(api_access_enabled: false)

    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "ping" }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")

    assert_response :service_unavailable
    log = RecordingStudioMcp::UsageLog.where(status_code: 503).order(:occurred_at).last
    assert log.failed
    assert_equal 503, log.status_code
    assert_equal "api_access_disabled", log.error_code
    assert_equal "public", log.api_key
  ensure
    setting&.update!(api_access_enabled: true)
  end

  test "public mcp records api_key and scrubbed tool errors" do
    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 1,
           method: "tools/call",
           params: { name: "missing_tool", arguments: { title: "Secret title" } }
         }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")

    assert_response :success
    log = RecordingStudioMcp::UsageLog.where(subject_name: "missing_tool").order(:occurred_at).last
    assert log.failed
    assert_equal "public", log.api_key
    assert_equal "tool_error", log.error_code
    refute_includes log.error_message.to_s, "Secret title"
    refute_includes log.attributes.values.map(&:to_s).join, "Secret title"
  end

  test "json rpc errors and unexpected exceptions are stored without leaking secrets" do
    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "not/a-method" }.to_json,
         headers: json_headers("Authorization" => "Bearer #{@public_token}")
    assert_response :success
    rpc_log = RecordingStudioMcp::UsageLog.where(method_name: "not/a-method").order(:occurred_at).last
    assert rpc_log.failed
    assert_equal "-32601", rpc_log.error_code
    assert_equal "public", rpc_log.api_key

    with_exploding_dispatcher do
      post "/recording_studio_mcp",
           params: {
             jsonrpc: "2.0",
             id: 2,
             method: "tools/call",
             params: { name: "list", arguments: { type: "Workspace", title: "Secret title" } }
           }.to_json,
           headers: json_headers("Authorization" => "Bearer #{@public_token}")
    end
    boom = RecordingStudioMcp::UsageLog.where(subject_name: "list", error_class: "RuntimeError")
                                       .order(:occurred_at).last
    refute_nil boom
    assert_equal "RuntimeError", boom.error_class
    refute_includes boom.error_message.to_s, "hunter2"
    refute_includes boom.error_message.to_s, "Secret title"
  end

  private

  def seed_failures!
    RecordingStudioMcp::UsageLog.create!(
      occurred_at: Time.current,
      method_name: "tools/call",
      subject_name: "list",
      status_code: 200,
      duration_ms: 12,
      rate_limited: false,
      failed: true,
      api_key: "public",
      error_code: "tool_error",
      error_message: "Unknown tool list. Bearer rsoauth_at_seededsecret"
    )
    RecordingStudioMcp::UsageLog.create!(
      occurred_at: Time.current,
      method_name: "tools/call",
      subject_name: "list",
      status_code: 200,
      duration_ms: 40,
      rate_limited: false,
      failed: false,
      api_key: "public"
    )
    @failing_secret = "whsec_#{SecureRandom.hex(8)}"
    RecordingStudioMcp::EventSubscription.create!(
      id: SecureRandom.uuid,
      owner_principal_id: "principal-#{SecureRandom.hex(4)}",
      event_name: "recording.updated",
      callback_url: "https://example.com/callback",
      callback_secret: @failing_secret,
      status: RecordingStudioMcp::EventSubscription::ACTIVE,
      expires_at: 1.day.from_now,
      failure_count: 2,
      last_error: "timeout"
    )
  end

  def with_denied_view
    original = RecordingStudioMcp::Api::Access.method(:can_view?)
    RecordingStudioMcp::Api::Access.define_singleton_method(:can_view?) { |_| false }
    yield
  ensure
    RecordingStudioMcp::Api::Access.define_singleton_method(:can_view?, original)
  end

  def with_exploding_dispatcher
    original = RecordingStudioMcp::Dispatcher.method(:call)
    RecordingStudioMcp::Dispatcher.define_singleton_method(:call) { |**_| raise "password=hunter2 Secret title" }
    yield
  ensure
    RecordingStudioMcp::Dispatcher.define_singleton_method(:call, original)
  end

  def json_headers(extra = {})
    { "Content-Type" => "application/json", "Accept" => "application/json" }.merge(extra)
  end

  def call_tool(name, **arguments)
    mcp(@staff_operations_token, "tools/call", name: name, arguments: arguments).fetch("result")
  end

  def mcp(token, method, **params)
    post named_mcp_path("operations"),
         params: { jsonrpc: "2.0", id: 1, method: method, params: params }.to_json,
         headers: json_headers("Authorization" => "Bearer #{token}")
    assert_response :success, response.body
    response.parsed_body
  end

  def issue_token(client:, access_recording:, api: "public", user: @staff)
    approved = approve_delegated_oauth(
      oauth_client: client,
      user: user,
      access_recording: access_recording,
      pkce: @pkce
    )
    token_url = api == "public" ? "/recording_studio_api/oauth/token" : named_api_token_path(api)
    post token_url, params: {
      grant_type: "authorization_code",
      client_id: client.client_id,
      code: approved.fetch(:code),
      redirect_uri: "http://127.0.0.1/callback",
      code_verifier: @pkce.fetch(:verifier)
    }
    assert_response :success, response.body
    JSON.parse(response.body).fetch("access_token")
  end
end
