# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class McpTypedInputContractTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  setup do
    @user = create_user
    @root_recording, = create_access_recording_for(user: @user)
    @oauth_client, = create_oauth_client(name: "MCP typed contract app")
    register_style_desk_action
    enable_type_action("Page", :style_desk)
    enable_type_action("Folder", :style_desk)
    page_tool = register_named_style_desk("Page")
    folder_tool = register_named_style_desk("Folder")
    rebuild_mcp_server(:public, extra: [page_tool, folder_tool])
  end

  teardown do
    restore_type_registration!("Page")
    restore_type_registration!("Folder")
    clear_action(:style_desk)
    Current.actor = nil if defined?(Current)
  end

  test "typed tools list and docs use the per-type contract then the static fallback" do
    page_tool = RecordingStudioMcp.tool_name("Page", :style_desk)
    folder_tool = RecordingStudioMcp.tool_name("Folder", :style_desk)
    token = client_credentials_token
    listed = tools_list(token).index_by { |tool| tool.fetch("name") }
    page = listed.fetch(page_tool).dig("inputSchema", "properties")
    folder = listed.fetch(folder_tool).dig("inputSchema", "properties")

    assert page.key?("heading")
    refute page.key?("style_source")
    refute page.key?("font")
    refute page.key?("colours")
    assert folder.key?("style_source")
    assert folder.key?("font")
    assert folder.key?("colours")
    refute folder.key?("heading")

    sign_in @user
    get "/admin/public-api/mcp-docs/openapi.json"
    assert_response :success, response.body
    spec = JSON.parse(response.body)
    docs = spec.dig("x-mcp", "tools").index_by { |tool| tool["name"] }
    catalog = RecordingStudioMcp::Catalog.new(api: :public)
    page_action = catalog.documentation_type("Page").fetch("capability_actions")
                         .find { |action| action["name"] == "style_desk" }
    folder_action = catalog.documentation_type("Folder").fetch("capability_actions")
                           .find { |action| action["name"] == "style_desk" }

    assert docs.fetch(page_tool).dig("inputSchema", "properties").key?("heading")
    refute docs.fetch(page_tool).dig("inputSchema", "properties").key?("style_source")
    assert_equal ["heading"], page_action.dig("params", "fields").keys
    assert docs.fetch(folder_tool).dig("inputSchema", "properties").key?("style_source")
    refute docs.fetch(folder_tool).dig("inputSchema", "properties").key?("heading")
    assert_equal %w[colours font style_source], folder_action.dig("params", "fields").keys.sort
  end

  private

  def register_style_desk_action
    RecordingStudioApi.register_capability_action(
      :style_desk,
      capability: :accessible,
      handler: ->(_context) { { json: { ok: true } } },
      input_contract: {
        fields: {
          style_source: { type: :string, required: false },
          font: { type: :string, required: false },
          colours: { type: :string, required: false }
        }
      },
      input_contract_for: lambda { |type:|
        case type.to_s
        when "Page"
          { fields: { heading: { type: :string, required: true } } }
        end
      }
    )
  end

  def register_named_style_desk(type)
    name = RecordingStudioMcp.tool_name(type, :style_desk)
    RecordingStudioMcp.register_tool(
      name: name,
      type: type,
      action: :style_desk,
      title: "Style #{type.downcase}",
      description: "Set style on a #{type.downcase}.",
      input: {},
      output: "ok"
    )
    name
  end

  def enable_type_action(type, *names)
    registry = RecordingStudioApi.configuration.fetch_api(:public).recordable_registry
    registrations = registry.instance_variable_get(:@registrations)
    @type_registrations ||= {}
    @type_registrations[type] = [registrations, registrations[type]]
    RecordingStudioApi.register_recordable_type_api(type, capability_actions: names)
  end

  def restore_type_registration!(type)
    registrations, previous = Array(@type_registrations&.delete(type))
    registrations[type] = previous if registrations && previous
  end

  def clear_action(name)
    store = RecordingStudioApi.configuration.action_registry.instance_variable_get(:@registrations)
    store&.delete(name.to_s)
  end

  def tools_list(token)
    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    JSON.parse(response.body).dig("result", "tools")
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
