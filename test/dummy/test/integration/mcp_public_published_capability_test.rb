# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class McpPublicPublishedCapabilityTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  SCOPE_MISS = "Resource was not found in this API scope"
  SECRET_ARGUMENT = "usage-secret-do-not-log"

  setup do
    @user = create_user
    @root_recording, = create_access_recording_for(user: @user)
    @viewer = create_user(email: "viewer-#{SecureRandom.hex(4)}@example.com")
    @editor = create_user(email: "editor-#{SecureRandom.hex(4)}@example.com")
    @view_access = grant_role!(@viewer, "view")
    @edit_access = grant_role!(@editor, "edit")
    @pkce = pkce_pair
    @oauth_client, = create_oauth_client(name: "Public published MCP")
    @ops_client, = create_oauth_client(name: "Ops published MCP", api: "operations")
    _admin_root, @admin_root_recording = create_admin_root_recording
    @admin_root_access = grant_or_bootstrap_access!(
      recording: @admin_root_recording,
      actor: @user,
      role: :admin
    )
    outsider = create_user(email: "outsider-#{SecureRandom.hex(4)}@example.com")
    @foreign_root, = create_access_recording_for(user: outsider, workspace_name: "Foreign #{SecureRandom.hex(4)}")
    @published = record_child(Page.create!(title: "Published"), parent: @foreign_root, root: @foreign_root, actor: outsider)
    @unpublished = record_child(Page.create!(title: "Draft"), parent: @foreign_root, root: @foreign_root, actor: outsider)
    @local = record_child(Page.create!(title: "Home"), parent: @root_recording)
    @seen = nil
    enable_page_actions(:public_hello, :plain_ping)
    register_plain_action(:public_hello, target: :public_published, required_role: :edit)
    register_plain_action(:plain_ping, required_role: :edit)
    RecordingStudioApi.register_public_target_check(
      "Page",
      check: ->(recording) { recording.id == @published.id }
    )
  end

  teardown do
    clear_actions(:public_hello, :plain_ping)
    restore_page_registration!
    clear_public_target_check("Page")
    Current.actor = nil if defined?(Current)
  end

  test "a flagged action reads a published recording in another root" do
    token = edit_token
    payload = call_tool(
      token,
      "capability_action",
      type: "Page",
      id: @published.id,
      action: "public_hello",
      params: { note: SECRET_ARGUMENT }
    )

    assert_equal @published.id, payload["id"]
    assert_equal true, payload["public_target"]
    assert_equal true, payload["readonly"]
    assert_equal true, @seen.public_target?
    assert @seen.recording.readonly?
    assert_equal @root_recording.id, @seen.root_recording.id

    log = RecordingStudioMcp::UsageLog.where(
      api_client_id: @oauth_client.id,
      subject_name: "capability_action"
    ).order(:occurred_at).last
    dumped = log.attributes.values.map(&:to_s).join
    refute_includes dumped, token
    refute_includes dumped, SECRET_ARGUMENT
    refute log.attributes.key?("arguments")
    refute log.attributes.key?("token")
  end

  test "a flagged action refuses a caller without the role on their workspace" do
    assert_tool_text(
      view_token,
      "capability_action",
      { type: "Page", id: @published.id, action: "public_hello" },
      RecordingStudioApi::AuthorizationError.for_required_role(:edit)
    )
    assert_nil @seen
  end

  test "a flagged action hides an unpublished recording in another root" do
    assert_tool_miss(
      edit_token,
      "capability_action",
      { type: "Page", id: @unpublished.id, action: "public_hello" }
    )
    assert_nil @seen
  end

  test "an unflagged action still misses a recording in another root" do
    assert_tool_miss(
      edit_token,
      "capability_action",
      { type: "Page", id: @published.id, action: "plain_ping" }
    )
    assert_nil @seen
  end

  test "public and operations tokens stay on their own MCP paths" do
    public_token = edit_token
    ops_token = issue_token(client: @ops_client, access_recording: @admin_root_access, api: "operations")

    post named_mcp_path("operations"),
         params: rpc("tools/call", name: "capability_action", arguments: {
           type: "Page", id: @published.id, action: "public_hello"
         }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{public_token}")
    assert_response :unauthorized

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "capability_action", arguments: {
           type: "Page", id: @published.id, action: "public_hello"
         }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{ops_token}")
    assert_response :unauthorized
  end

  private

  def record_child(recordable, parent:, root: @root_recording, actor: @user)
    Current.actor = actor
    RecordingStudio.record!(
      action: "created",
      recordable: recordable,
      root_recording: root,
      parent_recording: parent,
      actor: actor
    ).recording
  end

  def grant_role!(actor, role)
    Current.actor = @user
    result = RecordingStudioAccessible.grant_access(
      recording: @root_recording,
      actor: actor,
      role: role,
      manager_actor: @user
    )
    raise result.error unless result.success?

    result.value
  end

  def view_token
    issue_delegated_token(access_recording: @view_access, role: "view")
  end

  def edit_token
    issue_delegated_token(access_recording: @edit_access, role: "edit")
  end

  def register_plain_action(name, required_role:, target: nil)
    attrs = {
      capability: :public_published_probe,
      http_verb: :post,
      required_role: required_role,
      handler: lambda { |context|
        @seen = context
        {
          json: {
            id: context.recording&.id,
            public_target: context.public_target?,
            readonly: context.recording&.readonly?
          }
        }
      }
    }
    attrs[:target] = target if target
    RecordingStudioApi.register_capability_action(name, **attrs)
  end

  def enable_page_actions(*names)
    registry = RecordingStudioApi.configuration.fetch_api(:public).recordable_registry
    @page_registrations = registry.instance_variable_get(:@registrations)
    @previous_page = @page_registrations["Page"]
    RecordingStudioApi.register_recordable_type_api("Page", capability_actions: names)
  end

  def restore_page_registration!
    return unless @page_registrations && @previous_page

    @page_registrations["Page"] = @previous_page
  end

  def clear_actions(*names)
    store = RecordingStudioApi.configuration.action_registry.instance_variable_get(:@registrations)
    names.each { |name| store&.delete(name.to_s) }
  end

  def clear_public_target_check(type)
    checks = RecordingStudioApi.configuration.fetch_api(:public).public_target_checks
    checks.instance_variable_get(:@checks).delete(type.to_s)
  end

  def assert_tool_text(token, name, arguments, message)
    @seen = nil
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: arguments).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    result = JSON.parse(response.body).fetch("result")
    assert_equal true, result["isError"], response.body
    assert_equal mcp_tool_error_text(message), result.dig("content", 0, "text")
    assert_nil @seen
  end

  def assert_tool_miss(token, name, arguments)
    assert_tool_text(token, name, arguments, SCOPE_MISS)
  end

  def call_tool(token, name, **arguments)
    @seen = nil
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: arguments).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    payload = JSON.parse(response.body)
    assert payload["result"], response.body
    refute payload.dig("result", "isError"), response.body
    result = payload.fetch("result")
    result["structuredContent"].presence || JSON.parse(result.dig("content", 0, "text"))
  end

  def issue_delegated_token(access_recording:, role:)
    approved = approve_delegated_oauth(
      oauth_client: @oauth_client,
      user: @user,
      access_recording: access_recording,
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
    assert_response :success
    JSON.parse(response.body).fetch("access_token")
  end

  def issue_token(client:, access_recording:, api: "public")
    approved = approve_delegated_oauth(
      oauth_client: client,
      user: @user,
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

  def json_headers
    { "Content-Type" => "application/json", "Accept" => "application/json" }
  end

  def rpc(method, **params)
    { jsonrpc: "2.0", id: SecureRandom.random_number(1_000), method: method, params: params }
  end
end
