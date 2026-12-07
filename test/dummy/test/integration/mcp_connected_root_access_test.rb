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
    register_access_tools
  end

  teardown do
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
    assert_equal @root_recording.id, granted.dig("result", "structuredContent", "source_recording", "id")
    assert_equal "view", RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording).to_s

    revoked = post_tool(token, "revoke_access_to_workspace", actor_id: @viewer.id.to_s, actor_type: "User")
    refute revoked.dig("result", "isError"), revoked.to_json
    assert_nil RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording)
  end

  test "an omit-id grant with a view connection is refused" do
    view_user = create_user(email: "view-conn-#{SecureRandom.hex(4)}@example.com")
    view_access = grant_view_on_workspace(view_user)
    token = issue_delegated_token(access_recording: view_access, role: "view")

    granted = post_tool(token, "grant_access_to_workspace", role: "view", actor_id: @viewer.id.to_s, actor_type: "User")

    assert_equal true, granted.dig("result", "isError")
    assert_equal mcp_tool_error_text(RecordingStudioApi::AuthorizationError.for_required_role(:admin)),
                 granted.dig("result", "content", 0, "text")
    assert_nil RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording)
  end

  test "an omit-id grant with an admin connection grants through Accessible" do
    token = issue_delegated_token

    granted = post_tool(token, "grant_access_to_workspace", role: "view", actor_id: @viewer.id.to_s, actor_type: "User")

    refute granted.dig("result", "isError"), granted.to_json
    assert_equal false, granted.dig("result", "structuredContent", "invited")
    assert_equal "view", granted.dig("result", "structuredContent", "role")
    assert_equal @viewer.id, granted.dig("result", "structuredContent", "actor", "id")
    assert_equal "view", RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording).to_s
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
    assert_equal @root_recording.id, granted.dig("result", "structuredContent", "source_recording", "id")
    assert_equal "view", RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording).to_s

    revoked = post_tool(
      token,
      "revoke_access_to_workspace",
      id: @page.id.to_s,
      actor_id: @viewer.id.to_s,
      actor_type: "User"
    )
    refute revoked.dig("result", "isError"), revoked.to_json
    assert_nil RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording)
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
    assert_nil RecordingStudioAccessible.role_for(actor: @viewer, recording: @root_recording)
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

  test "a folder-anchored token keeps id required on folder grant and revoke" do
    folder = record_child(Folder.create!(name: "Anchored #{SecureRandom.hex(4)}"), parent: @root_recording)
    folder_access = RecordingStudioAccessible.grant_access(
      recording: folder,
      actor: @user,
      role: :admin,
      manager_actor: @user
    )
    raise folder_access.error unless folder_access.success?

    token = issue_delegated_token(access_recording: folder_access.value)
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

  def grant_view_on_workspace(actor)
    result = RecordingStudioAccessible.grant_access(
      recording: @root_recording,
      actor: actor,
      role: :view,
      manager_actor: @user
    )
    raise result.error unless result.success?

    result.value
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

  def issue_delegated_token(user: @user, access_recording: @access_recording, role: "admin")
    approved = approve_delegated_oauth(
      oauth_client: @oauth_client,
      user: user,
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
