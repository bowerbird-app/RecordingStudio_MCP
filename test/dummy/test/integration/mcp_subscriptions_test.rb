# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class McpSubscriptionsTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  setup do
    @user = create_user
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    @pkce = pkce_pair
    @oauth_client, = create_oauth_client(name: "MCP Watch App")
    Current.actor = @user
    @page_recording = @root_recording.record(Page, actor: @user) { |page| page.title = "Watch me" }
  end

  teardown do
    Current.actor = nil if defined?(Current)
  end

  test "resources list and read are scoped to the grant" do
    token = issue_delegated_token
    uri = "recording://#{@page_recording.id}"

    post "/recording_studio_mcp",
         params: rpc("resources/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    uris = JSON.parse(response.body).dig("result", "resources").map { |entry| entry["uri"] }
    assert_includes uris, uri

    post "/recording_studio_mcp",
         params: rpc("resources/read", uri: uri).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    text = JSON.parse(response.body).dig("result", "contents", 0, "text")
    assert_includes text, "Watch me"

    outsider = Workspace.create!(name: "Secret #{SecureRandom.hex(4)}")
    secret_root = RecordingStudio.create_root_recording!(outsider, actor: @user)
    post "/recording_studio_mcp",
         params: rpc("resources/read", uri: "recording://#{secret_root.id}").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_equal(-32_002, JSON.parse(response.body).dig("error", "code"))
  end

  test "get and subscriptions/listen return 405 on both endpoints with events on and off" do
    public_token = issue_delegated_token
    operations_token = issue_operations_token
    uri = "recording://#{@page_recording.id}"
    listen_body = {
      jsonrpc: "2.0",
      id: 4,
      method: "subscriptions/listen",
      params: {
        notifications: { resourceSubscriptions: [ uri ] },
        _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28" }
      }
    }.to_json
    previous = RecordingStudioMcp.configuration.events_enabled

    [ true, false ].each do |enabled|
      RecordingStudioMcp.configuration.events_enabled = enabled
      [
        [ "/recording_studio_mcp", public_token ],
        [ "/recording_studio_mcp/apis/operations", operations_token ]
      ].each do |path, token|
        get path, headers: {
          "Authorization" => "Bearer #{token}",
          "Accept" => "text/event-stream",
          "MCP-Protocol-Version" => "2025-06-18"
        }
        assert_response :method_not_allowed
        refute_equal "text/event-stream", response.media_type

        post path,
             params: listen_body,
             headers: {
               "Content-Type" => "application/json",
               "Accept" => "application/json, text/event-stream",
               "Authorization" => "Bearer #{token}",
               "MCP-Protocol-Version" => "2026-07-28",
               "Mcp-Method" => "subscriptions/listen"
             }
        assert_response :method_not_allowed
        refute_equal "text/event-stream", response.media_type
      end
    end
  ensure
    RecordingStudioMcp.configuration.events_enabled = previous
  end

  test "postgres notify payload reaches a second listener then local subscribers" do
    skip "Postgres LISTEN/NOTIFY needs a live Postgres adapter" unless RecordingStudioMcp::PostgresBus.enabled?

    ENV["RECORDING_STUDIO_MCP_POSTGRES_BUS"] = "1"
    RecordingStudioMcp::PostgresBus.start!
    recording_id = @page_recording.id
    uri = "recording://#{recording_id}"
    grant = Object.new
    grant.define_singleton_method(:accessible_recordings) do
      RecordingStudio::Recording.where(id: recording_id)
    end
    connection = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
    connection.subscribe(uri)

    received = Queue.new
    listening = Queue.new
    listen_connection = ActiveRecord::Base.connection_pool.checkout
    listen_thread = Thread.new do
      listen_connection.execute("LISTEN #{RecordingStudioMcp::PostgresBus::CHANNEL}")
      listening << true
      listen_connection.raw_connection.wait_for_notify(5) do |_channel, _pid, payload|
        received << payload
      end
    end
    listening.pop
    RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: @page_recording.id)
    listen_thread.join(6)
    payload = received.pop(timeout: 5)
    parsed = JSON.parse(payload)

    assert_equal "recording updated", parsed["event"]
    assert_equal @page_recording.id.to_s, parsed["id"]
    wait_until { connection.pending? }
    assert connection.pending?
  ensure
    RecordingStudioMcp::PostgresBus.stop!
    ENV.delete("RECORDING_STUDIO_MCP_POSTGRES_BUS")
    if defined?(listen_connection) && listen_connection
      begin
        listen_connection.execute("UNLISTEN #{RecordingStudioMcp::PostgresBus::CHANNEL}")
      rescue StandardError
        nil
      end
      ActiveRecord::Base.connection_pool.checkin(listen_connection)
    end
  end


  test "initialize advertises subscribe because dummy registered recording updated" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc(
           "initialize",
           protocolVersion: "2025-06-18",
           capabilities: {},
           clientInfo: { name: "test" }
         ).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal true, body.dig("result", "capabilities", "resources", "subscribe")
    assert response.headers["Mcp-Session-Id"].present?
  end

  private

  def json_headers
    { "Content-Type" => "application/json", "Accept" => "application/json" }
  end

  def rpc(method, **params)
    { jsonrpc: "2.0", id: SecureRandom.random_number(1_000), method: method, params: params }
  end

  def wait_until(timeout: 3)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      return if yield
      raise "timed out waiting" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

      sleep 0.05
    end
  end

  def issue_operations_token
    Current.actor = @user
    _admin_root, admin_recording = create_admin_root_recording(name: "Ops Watch #{SecureRandom.hex(4)}")
    admin_access = grant_or_bootstrap_access!(
      recording: admin_recording,
      actor: @user,
      role: :admin
    )
    ops_client, = create_oauth_client(name: "MCP Ops Watch #{SecureRandom.hex(4)}", api: "operations")
    pkce = pkce_pair
    approved = approve_delegated_oauth(
      oauth_client: ops_client,
      user: @user,
      access_recording: admin_access,
      role: "admin",
      pkce: pkce
    )
    post named_api_token_path("operations"), params: {
      grant_type: "authorization_code",
      client_id: ops_client.client_id,
      code: approved.fetch(:code),
      redirect_uri: "http://127.0.0.1/callback",
      code_verifier: pkce.fetch(:verifier)
    }
    assert_response :success, response.body
    JSON.parse(response.body).fetch("access_token")
  end

  def issue_delegated_token(role: "view")
    approved = approve_delegated_oauth(
      oauth_client: @oauth_client,
      user: @user,
      access_recording: @access_recording,
      role: role,
      pkce: @pkce
    )

    post "/recording_studio_api/oauth/token", params: {
      grant_type: "authorization_code",
      client_id: @oauth_client.client_id,
      code: approved.fetch(:code),
      redirect_uri: "http://127.0.0.1/callback",
      code_verifier: @pkce.fetch(:verifier)
    }

    assert_response :success, response.body
    JSON.parse(response.body).fetch("access_token")
  end
end
