# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class McpConnectedRootAccessTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  setup do
    @user = create_user
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    @page = record_page("Inside")
    outsider = create_user(email: "outsider-#{SecureRandom.hex(4)}@example.com")
    foreign_root, = create_access_recording_for(user: outsider, workspace_name: "Foreign #{SecureRandom.hex(4)}")
    @foreign = record_child(Page.create!(title: "Foreign"), parent: foreign_root, root: foreign_root, actor: outsider)
    @viewer = create_user(email: "viewer-#{SecureRandom.hex(4)}@example.com")
    @pkce = pkce_pair
    @oauth_client, = create_oauth_client(name: "MCP connected root #{SecureRandom.hex(4)}")
    @seen = nil
    register_access_tools
    register_workspace_access_handlers
  end

  teardown do
    clear_workspace_access_handlers
    Current.actor = nil if defined?(Current)
  end

  test "grant and revoke omit id and use the connected workspace" do
    token = issue_delegated_token
    grant_schema = listed_schema(token, "grant_access_to_workspace")
    revoke_schema = listed_schema(token, "revoke_access_to_workspace")
    folder_schema = listed_schema(token, "grant_access_to_folder")

    refute_includes Array(grant_schema["required"]), "id"
    refute_includes Array(revoke_schema["required"]), "id"
    assert_includes Array(folder_schema["required"]), "id"

    granted = post_tool(token, "grant_access_to_workspace", role: "view", actor_id: @viewer.id.to_s, actor_type: "User")
    refute granted.dig("result", "isError"), granted.to_json
    assert_equal @root_recording.id, granted.dig("result", "structuredContent", "id")
    assert_equal @root_recording.id, @seen.id

    revoked = post_tool(token, "revoke_access_to_workspace", actor_id: @viewer.id.to_s, actor_type: "User")
    refute revoked.dig("result", "isError"), revoked.to_json
    assert_equal @root_recording.id, revoked.dig("result", "structuredContent", "id")
    assert_equal @root_recording.id, @seen.id
  end

  test "grant and revoke resolve a child id to the connected workspace" do
    token = issue_delegated_token
    granted = post_tool(
      token,
      "grant_access_to_workspace",
      id: @page.id.to_s,
      role: "view",
      actor_id: @viewer.id.to_s,
      actor_type: "User"
    )
    refute granted.dig("result", "isError"), granted.to_json
    assert_equal @root_recording.id, granted.dig("result", "structuredContent", "id")
    assert_equal @root_recording.id, @seen.id

    revoked = post_tool(
      token,
      "revoke_access_to_workspace",
      id: @page.id.to_s,
      actor_id: @viewer.id.to_s,
      actor_type: "User"
    )
    refute revoked.dig("result", "isError"), revoked.to_json
    assert_equal @root_recording.id, revoked.dig("result", "structuredContent", "id")
    assert_equal @root_recording.id, @seen.id
  end

  test "grant and revoke still refuse an id outside the workspace" do
    token = issue_delegated_token
    grant = post_tool(
      token,
      "grant_access_to_workspace",
      id: @foreign.id.to_s,
      role: "view",
      actor_id: @viewer.id.to_s,
      actor_type: "User"
    )
    revoke = post_tool(
      token,
      "revoke_access_to_workspace",
      id: @foreign.id.to_s,
      actor_id: @viewer.id.to_s,
      actor_type: "User"
    )

    assert_equal true, grant.dig("result", "isError")
    assert_equal true, revoke.dig("result", "isError")
    assert_equal mcp_tool_error_text("Resource was not found in this API scope"),
                 grant.dig("result", "content", 0, "text")
    assert_equal mcp_tool_error_text("Resource was not found in this API scope"),
                 revoke.dig("result", "content", 0, "text")
  end

  test "folder grant and revoke still require id" do
    token = issue_delegated_token
    grant = post_tool(token, "grant_access_to_folder", role: "view", actor_id: @viewer.id.to_s, actor_type: "User")
    revoke = post_tool(token, "revoke_access_to_folder", actor_id: @viewer.id.to_s, actor_type: "User")

    assert_equal true, grant.dig("result", "isError")
    assert_equal true, revoke.dig("result", "isError")
    assert_includes grant.dig("result", "content", 0, "text"), "id is required"
    assert_includes revoke.dig("result", "content", 0, "text"), "id is required"
  end

  private

  def register_access_tools
    names = {
      "grant_access_to_workspace" => ["Workspace", :grant_access],
      "revoke_access_to_workspace" => ["Workspace", :revoke_access],
      "grant_access_to_folder" => ["Folder", :grant_access],
      "revoke_access_to_folder" => ["Folder", :revoke_access]
    }
    names.each do |name, (type, action)|
      RecordingStudioMcp.register_tool(
        name: name,
        type: type,
        action: action,
        title: name.tr("_", " ").capitalize,
        description: "#{action} on a #{type.downcase}.",
        input: {},
        output: "the result"
      )
    end
    rebuild_mcp_server(:public, extra: names.keys)
  end

  def register_workspace_access_handlers
    handler = lambda { |context|
      @seen = context.recording
      { json: { id: context.recording&.id } }
    }
    %i[grant_access revoke_access].each do |action|
      RecordingStudioApi.register_resource_handler("Workspace", action, handler: handler)
    end
  end

  def clear_workspace_access_handlers
    store = RecordingStudioApi.configuration.fetch_api(:public).resource_handler_registry.instance_variable_get(:@handlers)
    %i[grant_access revoke_access].each { |action| store&.delete(["Workspace", action.to_s]) }
  end

  def listed_schema(token, name)
    tools = tools_list(token)
    tool = tools.find { |entry| entry.fetch("name") == name }
    assert tool, tools.map { |entry| entry["name"] }.inspect
    tool.fetch("inputSchema")
  end

  def tools_list(token)
    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    JSON.parse(response.body).dig("result", "tools")
  end

  def post_tool(token, name, **arguments)
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: arguments).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    JSON.parse(response.body)
  end

  def rpc(method, **params)
    { jsonrpc: "2.0", id: SecureRandom.random_number(1_000), method: method, params: params }
  end

  def json_headers
    { "Content-Type" => "application/json", "Accept" => "application/json" }
  end

  def issue_delegated_token
    approved = approve_delegated_oauth(
      oauth_client: @oauth_client,
      user: @user,
      access_recording: @access_recording,
      role: "admin",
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

  def record_page(title)
    record_child(Page.create!(title: title), parent: @root_recording)
  end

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
end
