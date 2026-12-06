# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class McpNamedEndpointToolsTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  setup do
    @user = create_user
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    @oauth_client, = create_oauth_client(name: "MCP named endpoint app")
    RecordingStudioApi.register_endpoint(
      :show_current_identity,
      http_verb: :get,
      path: "current-identity",
      openapi: { summary: "Show current workspace" },
      handler: ->(_context) { { workspace: "studio" } }
    )
    RecordingStudioMcp.register_tool(
      name: "show_current_workspace",
      endpoint: :show_current_identity,
      title: "Show current workspace",
      description: "Show the workspace this connection is on.",
      input: {},
      output: "the workspace"
    )
    RecordingStudioMcp.register_server(:public, api: :public) do
      include_tools :show_current_workspace, :ping
    end
  end

  teardown do
    Current.actor = nil if defined?(Current)
  end

  test "a renamed endpoint tool is listed, documented, and callable by register_tool name" do
    token = client_credentials_token
    listed = tools_list(token).map { |tool| tool.fetch("name") }

    assert_includes listed, "show_current_workspace"
    refute_includes listed, "show_current_identity"

    sign_in @user
    get "/admin/public-api/mcp-docs/openapi.json"
    assert_response :success, response.body
    names = JSON.parse(response.body).dig("x-mcp", "tools").map { |tool| tool["name"] }

    assert_includes names, "show_current_workspace"
    refute_includes names, "show_current_identity"

    called = post_tool(token, "show_current_workspace")
    refute called.dig("result", "isError"), called.to_json
    assert_equal "studio", called.dig("result", "structuredContent", "workspace")

    unknown = post_tool(token, "show_current_identity")
    assert_equal true, unknown.dig("result", "isError")
    assert_includes unknown.dig("result", "content", 0, "text"), "Unknown tool show_current_identity"
  end

  private

  def tools_list(token)
    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    JSON.parse(response.body).dig("result", "tools")
  end

  def post_tool(token, name)
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: {}).to_json,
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

  def client_credentials_token
    provisioned = RecordingStudioApi::Services::ProvisionApiClient.call(
      access_point_recording: @root_recording,
      manager_actor: @user,
      role: "admin",
      name: "MCP client #{SecureRandom.hex(4)}"
    )
    assert provisioned.success?, provisioned.error

    credential = provisioned.value.fetch(:credential)
    issued = RecordingStudioApi::Services::IssueOauthAccessToken.call(
      grant_type: "client_credentials",
      client_id: credential.oauth_client_id,
      client_secret: provisioned.value.fetch(:token)
    )
    assert issued.success?, issued.error

    issued.value.fetch(:access_token)
  end
end
