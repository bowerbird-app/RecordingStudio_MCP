# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"

class MemoryIdempotencyRedis
  def initialize
    @entries = {}
  end

  attr_reader :entries

  def get(key)
    @entries[key]
  end

  def set(key, value, nx: false, ex: nil)
    return false if nx && @entries.key?(key)

    @entries[key] = value
    true
  end
end

class RepeatingPageCreate
  def self.call(context)
    parent = context.scoped_recordings.find_by(id: context.parent_id)
    title = write_title(context)
    actor = context.actor || context.api_client
    recording = RecordingStudio.record!(
      action: "created",
      recordable: Page.create!(title: title),
      root_recording: parent.root_recording || parent,
      parent_recording: parent,
      actor: actor
    ).recording
    { json: { "id" => recording.id.to_s, "title" => title }, status: :created }
  end

  def self.write_title(context)
    params = context.request_params
    params["title"] || params[:title]
  end
end

class OneShotWorkspaceNote
  class << self
    def reset!
      @tokens = []
      @calls = 0
    end

    def calls
      @calls.to_i
    end

    def call(context)
      @calls = calls + 1
      token = note_param(context, :token)
      if token.present? && @tokens.include?(token)
        raise RecordingStudioApi::InvalidActionInputError, "Blob is already attached"
      end

      @tokens << token if token.present?
      create_page(context, token.presence || "Note #{calls}")
    end

    def create_page(context, title)
      parent = context.recording
      recording = RecordingStudio.record!(
        action: "created",
        recordable: Page.create!(title: title),
        root_recording: parent.root_recording || parent,
        parent_recording: parent,
        actor: note_actor(context)
      ).recording
      { json: { "id" => recording.id.to_s, "title" => title } }
    end

    def note_param(context, name)
      params = context.params || {}
      params[name] || params[name.to_s]
    end

    def note_actor(context)
      grant = context.access_grant
      actor = grant.actor if grant.respond_to?(:actor)
      return actor if actor.present?

      grant.api_client
    end
  end
end

class QuoteNote
  class << self
    def reset!
      @calls = 0
    end

    def calls
      @calls.to_i
    end

    def call(context)
      @calls = calls + 1
      OneShotWorkspaceNote.create_page(context, "Quote #{calls}")
    end
  end
end

class PeekNote
  class << self
    def reset!
      @calls = 0
    end

    def calls
      @calls.to_i
    end

    def call(_context)
      @calls = calls + 1
      { json: { "calls" => @calls } }
    end
  end
end

class ParentFilteredPageIndex < RecordingStudioApi::Services::ResourceOperations::Index
  def filtered_recordings
    relation = super
    parent_id = context.parent_id.presence || params[:parent_id].presence
    return relation if parent_id.blank?

    relation.where(parent_recording_id: parent_id)
  end
end

class McpEndpointTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers

  setup do
    @user = create_user
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    @pkce = pkce_pair
    @oauth_client, = create_oauth_client(name: "MCP Test App")
  end

  teardown do
    Current.actor = nil if defined?(Current)
  end

  test "oauth mcp mount path stays aligned with mcp configuration" do
    assert_equal(
      RecordingStudioMcp::ProtectedResourceMetadata.mcp_mount_path,
      RecordingStudioOauth.configuration.mcp_mount_path
    )
    entry = RecordingStudioOauth.protected_resources.find(kind: :mcp)
    assert entry
    assert_equal "/recording_studio_mcp", entry.path
  end

  test "unauthenticated post returns 401 with mcp protected resource metadata" do
    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "initialize" }.to_json,
         headers: json_headers

    assert_response :unauthorized
    www = response.headers["WWW-Authenticate"]
    assert_includes www, 'resource_metadata="'
    assert_includes www, "/.well-known/oauth-protected-resource/recording_studio_mcp"
    refute_includes www, 'resource_metadata="http://www.example.com/.well-known/oauth-protected-resource"'
  end

  test "unauthenticated get returns 401 with the same discovery header" do
    get "/recording_studio_mcp"

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], 'resource_metadata="'
  end

  test "garbage bearer returns 401 invalid_token" do
    post "/recording_studio_mcp",
         params: rpc("initialize").to_json,
         headers: json_headers.merge("Authorization" => "Bearer not-a-token")

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], 'error="invalid_token"'
  end

  test "present origin must match the request or configured origins" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge(
           "Authorization" => "Bearer #{token}",
           "Origin" => "https://attacker.example"
         )

    assert_response :forbidden
    assert_equal "invalid_origin", JSON.parse(response.body).fetch("error")

    RecordingStudioMcp.configuration.allowed_origins = ["https://assistant.example"]
    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge(
           "Authorization" => "Bearer #{token}",
           "Origin" => "https://assistant.example"
         )

    assert_response :success
  ensure
    RecordingStudioMcp.configuration.allowed_origins = []
  end

  test "bad origin is rejected before authentication" do
    post "/recording_studio_mcp",
         params: rpc("initialize").to_json,
         headers: json_headers.merge("Origin" => "https://attacker.example")

    assert_response :forbidden
    assert_equal "invalid_origin", JSON.parse(response.body).fetch("error")
  end

  test "subsequent requests reject unsupported protocol versions" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge(
           "Authorization" => "Bearer #{token}",
           "MCP-Protocol-Version" => "1999-01-01"
         )

    assert_response :bad_request
    error = JSON.parse(response.body).fetch("error")
    assert_equal "unsupported_protocol_version", error.fetch("code")
    assert_equal RecordingStudioMcp::Configuration::SUPPORTED_PROTOCOL_VERSIONS,
                 error.dig("details", "supported_versions")
  end

  test "subsequent requests accept supported and missing protocol versions" do
    token = issue_delegated_token

    ["2025-06-18", nil].each do |version|
      headers = json_headers.merge("Authorization" => "Bearer #{token}")
      headers["MCP-Protocol-Version"] = version if version
      post "/recording_studio_mcp", params: rpc("tools/list").to_json, headers: headers

      assert_response :success
    end
  end

  test "bearer from oauth token can list workspaces" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    payload = JSON.parse(response.body)
    records = tool_payload(payload).fetch("records")
    names = records.map { |record| record["name"] }

    assert_equal false, payload.dig("result", "isError")
    assert_includes names, @root_recording.recordable.name
  end

  test "capability_action ping is authorized through accessible" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc(
           "tools/call",
           name: "capability_action",
           arguments: { type: "Workspace", id: @root_recording.id, action: "ping" }
         ).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    payload = JSON.parse(response.body)
    body = tool_payload(payload)

    assert_equal false, payload.dig("result", "isError")
    assert_equal true, body["ok"]
    assert_equal @root_recording.id, body["id"]
  end

  test "authenticated get is not a json-rpc transport" do
    token = issue_delegated_token

    get "/recording_studio_mcp", headers: { "Authorization" => "Bearer #{token}" }

    assert_response :method_not_allowed
  end

  test "voided grant is rejected on the next mcp call" do
    token = issue_delegated_token
    authorization = RecordingStudioOauth::OauthAuthorization.find_by!(
      oauth_client: @oauth_client,
      manager_actor: @user
    )
    RecordingStudioOauth::Services::VoidOauthAuthorization.call(authorization: authorization)

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], 'error="invalid_token"'
  end

  test "a revoked oauth token calling a tool is refused with 401" do
    token = issue_delegated_token
    authorization = RecordingStudioOauth::OauthAuthorization.find_by!(
      oauth_client: @oauth_client,
      manager_actor: @user
    )
    authorization.access_tokens.find_each(&:revoke!)

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], 'error="invalid_token"'
  end

  test "list does not include a workspace outside the grant" do
    token = issue_delegated_token
    outsider = Workspace.create!(name: "Secret #{SecureRandom.hex(4)}")
    RecordingStudio.create_root_recording!(outsider, actor: @user)

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    records = tool_payload(JSON.parse(response.body)).fetch("records")
    names = records.map { |record| record["name"] }
    assert_includes names, @root_recording.recordable.name
    refute_includes names, outsider.name
  end

  test "oauth mcp update records authorized_by and uses the API write actor" do
    token = issue_delegated_token(role: "edit")
    grant = RecordingStudioMcp::Authenticator.access_grant("Bearer #{token}").access_grant
    Current.actor = nil
    Current.impersonator = nil

    created = call_tool(token, "create", type: "Page", parent_id: @root_recording.id, title: "Authorized page")
    updated = call_tool(
      token,
      "update",
      type: "Page",
      id: created.fetch("id"),
      title: "Authorized page renamed"
    )

    assert_equal "Authorized page renamed", updated["title"]
    recording = RecordingStudio::Recording.find(created.fetch("id"))
    event = recording.events.find_by!(action: "updated")
    metadata = event.metadata.with_indifferent_access

    assert_equal grant.actor, event.actor
    assert_equal @oauth_client, event.impersonator
    assert_equal "User", metadata[:authorized_by_type]
    assert_equal @user.id, metadata[:authorized_by_id]
    assert_nil Current.actor
    assert_nil Current.impersonator

    Current.actor = @user
    @root_recording.revise(recording) { |page| page.title = "Edited outside MCP" }
    outside = recording.events.where(action: "updated").first

    assert_equal @user, outside.actor
    refute outside.metadata.with_indifferent_access.key?(:authorized_by_type)
  ensure
    Current.actor = nil
    Current.impersonator = nil
  end

  test "oauth mcp update stores the same authorized_by as the http api" do
    token = issue_delegated_token(role: "edit")
    auth = RecordingStudioMcp::Authenticator.access_grant("Bearer #{token}")
    assert_equal @user, auth.access_grant.authorized_by

    created = call_tool(token, "create", type: "Page", parent_id: @root_recording.id, title: "Shared page")
    call_tool(token, "update", type: "Page", id: created.fetch("id"), title: "Shared page from MCP")
    recording = RecordingStudio::Recording.find(created.fetch("id"))
    mcp_event = recording.events.find_by!(action: "updated")

    patch "/recording_studio_api/api/v1/pages/#{recording.id}",
          params: { title: "Shared page from API" },
          headers: { "Authorization" => "Bearer #{token}", "Accept" => "application/json" }

    assert_response :success, response.body
    api_event = recording.events.where(action: "updated").where.not(id: mcp_event.id).order(:created_at, :id).last
    assert api_event, response.body
    mcp_metadata = mcp_event.metadata.with_indifferent_access
    api_metadata = api_event.metadata.with_indifferent_access

    refute_equal mcp_event.id, api_event.id
    assert_equal "User", api_metadata[:authorized_by_type]
    assert_equal @user.id, api_metadata[:authorized_by_id]
    assert_equal api_metadata[:authorized_by_type], mcp_metadata[:authorized_by_type]
    assert_equal api_metadata[:authorized_by_id], mcp_metadata[:authorized_by_id]
  end

  test "client credentials mcp update does not record authorized_by" do
    token = client_credentials_token
    Current.actor = nil
    Current.impersonator = nil

    created = call_tool(token, "create", type: "Page", parent_id: @root_recording.id, title: "Client page")
    call_tool(token, "update", type: "Page", id: created.fetch("id"), title: "Client page renamed")

    recording = RecordingStudio::Recording.find(created.fetch("id"))
    event = recording.events.find_by!(action: "updated")

    assert_equal "RecordingStudioApi::ApiClient", event.actor_type
    assert_nil event.impersonator
    refute event.metadata.with_indifferent_access.key?(:authorized_by_type)
    refute event.metadata.with_indifferent_access.key?(:authorized_by_id)
    assert_nil Current.actor
    assert_nil Current.impersonator
  end

  test "create and show go through the named api" do
    token = issue_delegated_token(role: "edit")

    post "/recording_studio_mcp",
         params: rpc(
           "tools/call",
           name: "create",
           arguments: {
             type: "Page",
             parent_id: @root_recording.id,
             title: "Created via MCP"
           }
         ).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    created = tool_payload(JSON.parse(response.body))
    id = created["id"]
    assert_equal "Created via MCP", created["title"]

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "show", arguments: { type: "Page", id: id }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    shown = tool_payload(JSON.parse(response.body))
    assert_equal "Created via MCP", shown["title"]
  end

  test "tools list names dummy types including Folder and Page" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    tools = JSON.parse(response.body).dig("result", "tools")
    names = tools.map { |tool| tool["name"] }
    list_enum = tools.find { |tool| tool["name"] == "list" }.dig("inputSchema", "properties", "type", "enum")
    describe_enum = tools.find { |tool| tool["name"] == "describe" }.dig("inputSchema", "properties", "type", "enum")

    assert_includes names, "describe"
    assert_includes names, "ping"
    assert_includes list_enum, "Folder"
    assert_includes list_enum, "Page"
    assert_includes list_enum, "Workspace"
    assert_equal list_enum, describe_enum
  end

  test "tools call dispatches the registered ping endpoint" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "ping", arguments: {}).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    payload = JSON.parse(response.body)
    body = tool_payload(payload)

    assert_equal false, payload.dig("result", "isError")
    assert_equal true, body["ok"]
  end

  test "describe page shows title writable" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "describe", arguments: { type: "Page" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    payload = JSON.parse(response.body)
    described = tool_payload(payload)

    refute payload.dig("result", "isError")
    assert_equal(
      "Nested items such as attachments and locations are managed through the parent " \
      "type's tools, not as their own types.",
      described.fetch("nesting")
    )
    assert_includes described.fetch("tools"), "list"
    assert_includes described.fetch("tools"), "create"
    title = described.fetch("writable_fields").find { |field| field["name"] == "title" }
    assert_equal "string", title.fetch("type")
    assert_equal false, described.dig("parent", "root")
    assert_includes described.dig("parent", "allowed_parent_types"), "Workspace"
    assert_equal [], described.fetch("capability_actions")
  end

  test "describe workspace is lean" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "describe", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    described = tool_payload(JSON.parse(response.body))

    assert_includes described.fetch("tools"), "capability_action"
    assert described["description"].present?
    assert described.fetch("writable_fields").any? { |field| field["name"] == "name" }
    ping = described.fetch("capability_actions").find { |action| action["name"] == "ping" }
    assert_equal "ping", ping.fetch("name")
    assert_equal %w[quiet loud], ping.dig("params", "fields", "style", "enum")
  end

  test "list with pagination_token reaches page two when has_more" do
    token = issue_delegated_token(role: "edit")
    3.times do |index|
      post "/recording_studio_mcp",
           params: rpc(
             "tools/call",
             name: "create",
             arguments: {
               type: "Page",
               parent_id: @root_recording.id,
               title: "Paged #{index} #{SecureRandom.hex(4)}"
             }
           ).to_json,
           headers: json_headers.merge("Authorization" => "Bearer #{token}")
      assert_response :success, response.body
    end

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Page", limit: 2 }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    first = tool_payload(JSON.parse(response.body))
    assert_equal true, first.dig("meta", "has_more")
    token_value = first.dig("meta", "next_pagination_token")
    refute_nil token_value
    first_ids = first.fetch("records").map { |record| record["id"] }

    post "/recording_studio_mcp",
         params: rpc(
           "tools/call",
           name: "list",
           arguments: { type: "Page", limit: 2, pagination_token: token_value }
         ).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    second = tool_payload(JSON.parse(response.body))
    second_ids = second.fetch("records").map { |record| record["id"] }
    assert second_ids.any?
    assert_empty first_ids & second_ids
  end

  test "list parent_id returns only that parent's children and skips records outside the grant" do
    original_types = RecordingStudioMcp.configuration.list_parent_id_types
    RecordingStudioMcp.configuration.list_parent_id_types = %w[Page]
    RecordingStudioApi.register_resource_handler("Page", :index, handler: ParentFilteredPageIndex)

    token = issue_delegated_token(role: "edit")
    left = record_child(Folder.create!(name: "Left #{SecureRandom.hex(4)}"), parent: @root_recording)
    right = record_child(Folder.create!(name: "Right #{SecureRandom.hex(4)}"), parent: @root_recording)
    left_page = record_child(Page.create!(title: "Left page #{SecureRandom.hex(4)}"), parent: left)
    right_page = record_child(Page.create!(title: "Right page #{SecureRandom.hex(4)}"), parent: right)

    outsider = create_user(email: "outsider-#{SecureRandom.hex(4)}@example.com")
    outsider_root, = create_access_recording_for(user: outsider)
    outsider_page = record_child(
      Page.create!(title: "Secret page #{SecureRandom.hex(4)}"),
      parent: outsider_root,
      root: outsider_root,
      actor: outsider
    )

    post "/recording_studio_mcp",
         params: rpc("tools/list").to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")
    assert_response :success
    list_tool = JSON.parse(response.body).dig("result", "tools").find { |tool| tool["name"] == "list" }
    assert list_tool.dig("inputSchema", "properties", "parent_id")

    left_ids = call_tool(token, "list", type: "Page", parent_id: left.id).fetch("records").map { |record| record["id"] }
    right_ids = call_tool(token, "list", type: "Page", parent_id: right.id).fetch("records").map { |record| record["id"] }

    assert_equal [left_page.id.to_s], left_ids
    assert_equal [right_page.id.to_s], right_ids
    refute_includes left_ids, outsider_page.id.to_s
    refute_includes right_ids, outsider_page.id.to_s
  ensure
    RecordingStudioMcp.configuration.list_parent_id_types = original_types
    clear_page_index_handler
  end

  test "unknown type error lists allowed types" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Nope" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal true, payload.dig("result", "isError")
    message = payload.dig("result", "content", 0, "text")
    assert_includes message, "Unknown type Nope"
    assert_includes message, "Folder"
    assert_includes message, "Page"
    assert_includes message, "Workspace"
  end

  test "create with a disallowed parent is a tool error from API InvalidActionInputError" do
    token = issue_delegated_token(role: "edit")
    parent_page = call_tool(
      token,
      "create",
      type: "Page",
      parent_id: @root_recording.id,
      title: "Parent page"
    )

    post "/recording_studio_mcp",
         params: rpc(
           "tools/call",
           name: "create",
           arguments: { type: "Page", parent_id: parent_page.fetch("id"), title: "Nested page" }
         ).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    payload = JSON.parse(response.body)
    assert_equal true, payload.dig("result", "isError")
    message = payload.dig("result", "content", 0, "text")
    assert_includes message, "Page cannot be recorded under Page"
    refute_includes message, "parent_id"
    assert_equal "parent_id", payload.dig("result", "structuredContent", "details", 0, "attribute")
  end

  test "mcp does not serve records when api access is disabled" do
    token = issue_delegated_token
    setting = RecordingStudioApi::ApiSetting.find_or_create_by!(key: "api")
    setting.update!(api_access_enabled: false)

    post "/recording_studio_mcp",
         params: rpc("tools/call", name: "list", arguments: { type: "Workspace" }).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :service_unavailable
    assert_equal "api_access_disabled", JSON.parse(response.body).dig("error", "code")
  ensure
    setting&.update!(api_access_enabled: true)
  end

  test "origin unsuffixed protected resource is not the api document" do
    get "/.well-known/oauth-protected-resource"

    assert_response :not_found
  end

  test "oauth engine protected resource still advertises the api identity" do
    get "/recording_studio_oauth/.well-known/oauth-protected-resource"

    assert_response :success
    body = JSON.parse(response.body)
    assert_includes body.fetch("resource"), "/recording_studio_api"
    assert body.fetch("authorization_servers").any?
  end

  test "path inserted api protected resource comes from oauth" do
    get "/.well-known/oauth-protected-resource/recording_studio_api/api"

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "#{request.base_url}/recording_studio_api/api", body.fetch("resource")
  end

  test "mcp protected resource metadata uses the mcp url" do
    get "/.well-known/oauth-protected-resource/recording_studio_mcp"

    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "#{request.base_url}/recording_studio_mcp", body.fetch("resource")
    refute_includes body.fetch("resource"), "recording_studio_api"
    assert_includes body.fetch("authorization_servers").first, "/recording_studio_oauth"
  end

  test "chatgpt modern discover then tools list" do
    token = issue_delegated_token
    envelope = chatgpt_discover_meta
    headers = json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )

    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "server/discover", params: { _meta: envelope } }.to_json,
         headers: headers

    assert_response :success, response.body
    discover = JSON.parse(response.body).fetch("result")
    assert_equal "complete", discover.fetch("resultType")
    assert_equal RecordingStudioMcp::Configuration::SUPPORTED_PROTOCOL_VERSIONS, discover.fetch("supportedVersions")
    refute discover.key?("protocolVersions")
    refute discover.key?("serverInfo")
    assert_equal true, discover.dig("capabilities", "tools", "listChanged")
    assert_equal true, discover.dig("capabilities", "resources", "subscribe")
    assert_equal({}, discover.dig("capabilities", "extensions", "io.modelcontextprotocol/skills"))
    assert_equal({}, discover.dig("capabilities", "events"))
    assert discover.fetch("instructions").present?
    assert_equal 0, discover.fetch("ttlMs")
    assert_equal "private", discover.fetch("cacheScope")
    assert_equal(
      { "name" => "recording-studio", "version" => RecordingStudioMcp::VERSION },
      discover.dig("_meta", "io.modelcontextprotocol/serverInfo")
    )

    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 2, method: "tools/list", params: { _meta: envelope } }.to_json,
         headers: headers

    assert_response :success, response.body
    listed = JSON.parse(response.body).fetch("result")
    names = listed.fetch("tools").map { |tool| tool.fetch("name") }
    assert_equal "complete", listed.fetch("resultType")
    assert_includes names, "list"
    assert_includes names, "describe"
    assert_includes names, "demo_progress"
    assert_includes names, "ping"
  end

  test "tools list uses protocol version from params meta when the header is missing" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 4,
           method: "tools/list",
           params: { _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28" } }
         }.to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    listed = JSON.parse(response.body).fetch("result")
    assert_equal "complete", listed.fetch("resultType")
    assert_equal 0, listed.fetch("ttlMs")
  end

  test "modern requests reject a protocol version header that disagrees with params meta" do
    token = issue_delegated_token

    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 3,
           method: "tools/list",
           params: { _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28" } }
         }.to_json,
         headers: json_headers.merge(
           "Authorization" => "Bearer #{token}",
           "MCP-Protocol-Version" => "2025-06-18"
         )

    assert_response :bad_request
    error = JSON.parse(response.body).fetch("error")
    assert_equal(-32_020, error.fetch("code"))
    assert_includes error.fetch("message"), "2025-06-18"
    assert_includes error.fetch("message"), "2026-07-28"
  end

  test "repeat create with the same idempotency key returns one record" do
    token = issue_delegated_token(role: "edit")

    with_memory_idempotency_store do |memory|
      repeat_create(token, memory, argument: "page-argument-1")
      repeat_create(token, memory, header: "page-header-1")
    end
  end

  test "a create with the same key and a different input is an idempotency mismatch" do
    token = issue_delegated_token(role: "edit")

    with_memory_idempotency_store do
      arguments = {
        type: "Page",
        parent_id: @root_recording.id,
        title: "First page",
        idempotency_key: "page-mismatch-1"
      }
      first = successful_tool(token, "create", arguments)
      before = page_count
      body = post_tool(token, "create", arguments.merge(title: "Second page"))
      message = body.dig("result", "content", 0, "text").to_s

      assert_equal true, body.dig("result", "isError"), message
      assert_equal mcp_tool_error_text("Idempotency key already used with different parameters"), message
      assert_equal "idempotency_key_reused", body.dig("result", "structuredContent", "code")
      refute body.dig("result", "structuredContent").key?("fingerprint")
      assert_equal before, page_count
      assert_equal first.fetch("id"), successful_tool(token, "create", arguments).fetch("id")
    end
  end

  test "repeat create through a custom create handler returns one record" do
    token = issue_delegated_token(role: "edit")
    RecordingStudioApi.register_resource_handler("Page", :create, handler: RepeatingPageCreate)

    with_memory_idempotency_store do |memory|
      repeat_create(token, memory, argument: "handler-argument-1")
      repeat_create(token, memory, header: "handler-header-1")
    end
  ensure
    clear_page_create_handler
  end

  test "a custom create with the same key and a different input is an idempotency mismatch" do
    token = issue_delegated_token(role: "edit")
    RecordingStudioApi.register_resource_handler("Page", :create, handler: RepeatingPageCreate)

    with_memory_idempotency_store do
      arguments = {
        type: "Page",
        parent_id: @root_recording.id,
        title: "Handler first",
        idempotency_key: "handler-mismatch-1"
      }
      first = successful_tool(token, "create", arguments)
      before = page_count
      body = post_tool(token, "create", arguments.merge(title: "Handler second"))
      message = body.dig("result", "content", 0, "text").to_s

      assert_equal true, body.dig("result", "isError"), message
      assert_equal mcp_tool_error_text("Idempotency key already used with different parameters"), message
      assert_equal "idempotency_key_reused", body.dig("result", "structuredContent", "code")
      assert_equal before, page_count
      assert_equal first.fetch("id"), successful_tool(token, "create", arguments).fetch("id")
    end
  ensure
    clear_page_create_handler
  end

  test "a custom create stored without a fingerprint still replays" do
    token = issue_delegated_token(role: "edit")
    RecordingStudioApi.register_resource_handler("Page", :create, handler: RepeatingPageCreate)

    with_memory_idempotency_store do |memory|
      arguments = {
        type: "Page",
        parent_id: @root_recording.id,
        title: "Stored plain",
        idempotency_key: "handler-plain-1"
      }
      first = successful_tool(token, "create", arguments)
      before = page_count
      strip_stored_fingerprints(memory)
      second = successful_tool(token, "create", arguments)

      assert_equal first.fetch("id"), second.fetch("id")
      assert_equal before, page_count
    end
  ensure
    clear_page_create_handler
  end

  test "short type names resolve registered types and reject unregistered ones" do
    token = issue_delegated_token(role: "edit")
    created = call_tool(token, "create", type: "Page", parent_id: @root_recording.id, title: "Named page")
    shown = call_tool(token, "show", type: "Page", id: created.fetch("id"))
    listed = call_tool(token, "list", type: "Page")
    described = call_tool(token, "describe", type: "Page")

    assert_includes [created["type"], created["recordable_type"]], "Page"
    assert_equal created.fetch("id"), shown.fetch("id")
    assert listed.fetch("records").any?
    assert_equal "Page", described.fetch("type")

    ["Attachment", "Location", "RecordingStudioAttachable::Attachment", "RecordingStudio::Location::Location"].each do |type_name|
      %w[list show create describe].each do |tool|
        arguments = { type: type_name, id: created.fetch("id"), parent_id: @root_recording.id, title: "Nope" }
        body = post_tool(token, tool, arguments)
        message = body.dig("result", "content", 0, "text").to_s

        assert_equal true, body.dig("result", "isError"), message
        assert_includes message, "Unknown type #{type_name}"
        assert_includes message, "Allowed types:"
      end
    end
  end

  test "repeat capability action with the same idempotency key returns one record" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      with_memory_idempotency_store do
        repeat_note(token, argument: "note-argument-1")
        repeat_note(token, header: "note-header-1")
        repeat_note(token, params_key: "note-params-1")
      end
    end
  end

  test "the same capability key with different input is refused" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      with_memory_idempotency_store do
        arguments = note_arguments("shared-input", token: "blob-a")
        first = successful_tool(token, "capability_action", arguments)
        before = page_count
        calls = OneShotWorkspaceNote.calls
        changed = note_arguments("shared-input", token: "blob-b")
        body = post_tool(token, "capability_action", changed)
        message = body.dig("result", "content", 0, "text").to_s

        assert_equal true, body.dig("result", "isError"), message
        assert_equal mcp_tool_error_text("Idempotency key already used with different parameters"), message
        assert_equal "idempotency_key_reused", body.dig("result", "structuredContent", "code")
        refute body.dig("result", "structuredContent").key?("fingerprint")
        assert_equal before, page_count
        assert_equal calls, OneShotWorkspaceNote.calls
        assert_equal first.fetch("id"), successful_tool(token, "capability_action", arguments).fetch("id")
      end
    end
  end

  test "a stored capability result without a fingerprint still replays" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      arguments = note_arguments("note-plain-1", token: "blob-plain")
      with_memory_idempotency_store do |memory|
        first = successful_tool(token, "capability_action", arguments)
        before = page_count
        calls = OneShotWorkspaceNote.calls
        strip_stored_fingerprints(memory)
        second = successful_tool(token, "capability_action", arguments)

        assert_equal first.fetch("id"), second.fetch("id")
        assert_equal before, page_count
        assert_equal calls, OneShotWorkspaceNote.calls
      end
    end
  end

  test "a new capability idempotency key creates another record" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      with_memory_idempotency_store do
        before = page_count
        first = successful_tool(token, "capability_action", note_arguments("key-a", token: "blob-a"))
        second = successful_tool(token, "capability_action", note_arguments("key-b", token: "blob-b"))

        refute_equal first.fetch("id"), second.fetch("id")
        assert_equal before + 2, page_count
      end
    end
  end

  test "an unflagged capability action ignores the idempotency key" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      arguments = note_arguments("quote-1", token: nil, action: "add_quote")
      before = page_count
      calls = QuoteNote.calls
      first = successful_tool(token, "capability_action", arguments)
      second = successful_tool(token, "capability_action", arguments)

      refute_equal first.fetch("id"), second.fetch("id")
      assert_equal before + 2, page_count
      assert_equal calls + 2, QuoteNote.calls
    end
  end

  test "capability action without an idempotency key runs again" do
    token = issue_delegated_token(role: "edit")

    with_note_actions do
      arguments = note_arguments(nil, token: "once").except(:idempotency_key)
      before = page_count
      first = successful_tool(token, "capability_action", arguments)
      body = post_tool(token, "capability_action", arguments)
      message = body.dig("result", "content", 0, "text").to_s

      assert_equal true, body.dig("result", "isError"), message
      assert_includes message, "Blob is already attached"
      assert_equal before + 1, page_count
      refute_includes message, first.fetch("id")
    end
  end

  test "a read capability action ignores an idempotency key" do
    token = issue_delegated_token(role: "edit")
    with_note_actions do
      arguments = note_arguments("peek-1", token: nil, action: "peek_note")
      with_memory_idempotency_store do |memory|
        stored = memory.entries.size
        first = successful_tool(token, "capability_action", arguments)
        second = successful_tool(token, "capability_action", arguments)

        assert_equal 1, first.fetch("calls")
        assert_equal 2, second.fetch("calls")
        assert_equal stored, memory.entries.size
      end
    end
  end

  test "a role that cannot run the action does not receive the stored capability result" do
    edit = issue_delegated_token(role: "edit")
    viewer = create_user(email: "viewer-#{SecureRandom.hex(4)}@example.com")
    Current.actor = @user
    granted = RecordingStudioAccessible.grant_access(
      recording: @root_recording,
      actor: viewer,
      role: "view",
      manager_actor: @user
    )
    assert granted.success?, granted.error
    view = issue_delegated_token(role: "view", user: viewer, access_recording: granted.value, manager: @user)
    assert_equal grant_client_id(edit), grant_client_id(view)

    with_note_actions do
      arguments = note_arguments("note-role-1", token: "blob-role")
      with_memory_idempotency_store do
        first = successful_tool(edit, "capability_action", arguments)
        before = page_count
        body = post_tool(view, "capability_action", arguments)
        message = body.dig("result", "content", 0, "text").to_s

        assert_equal true, body.dig("result", "isError"), message
        refute_includes message, first.fetch("id")
        assert_equal before, page_count
      end
    end
  end

  test "a custom capability handler replays the first result" do
    token = issue_delegated_token(role: "edit")
    with_note_actions do
      arguments = note_arguments("handler-1", token: "blob-handler", action: "add_file")
      RecordingStudioApi.register_resource_handler(
        "Folder", :add_file, handler: OneShotWorkspaceNote, creates: true
      )
      with_memory_idempotency_store do
        before = page_count
        calls = OneShotWorkspaceNote.calls
        first = successful_tool(token, "capability_action", arguments)
        second = successful_tool(token, "capability_action", arguments)

        assert_equal first.fetch("id"), second.fetch("id")
        assert_equal before + 1, page_count
        assert_equal calls + 1, OneShotWorkspaceNote.calls
      end
    end
  end

  test "cursor shaped discovery matches www authenticate resource metadata" do
    post "/recording_studio_mcp",
         params: { jsonrpc: "2.0", id: 1, method: "initialize" }.to_json,
         headers: json_headers

    assert_response :unauthorized
    metadata_url = response.headers["WWW-Authenticate"][/resource_metadata="([^"]+)"/, 1]
    path = URI.parse(metadata_url).request_uri

    get path
    assert_response :success
    body = JSON.parse(response.body)
    assert_equal "#{request.base_url}/recording_studio_mcp", body.fetch("resource")
  end

  private

  def json_headers
    { "Content-Type" => "application/json", "Accept" => "application/json" }
  end

  def chatgpt_discover_meta
    {
      "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
      "io.modelcontextprotocol/clientInfo" => { "name" => "openai-mcp", "version" => "0.0.1" },
      "io.modelcontextprotocol/clientCapabilities" => {
        "experimental" => { "openai/visibility" => {} },
        "extensions" => { "io.modelcontextprotocol/ui" => {} }
      }
    }
  end

  def rpc(method, **params)
    { jsonrpc: "2.0", id: SecureRandom.random_number(1_000), method: method, params: params }
  end

  def tool_payload(payload)
    result = payload.fetch("result")
    return result.fetch("structuredContent") if result["structuredContent"].present?

    JSON.parse(result.dig("content", 0, "text"))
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

  def clear_page_index_handler
    delete_page_handler("index")
  end

  def clear_page_create_handler
    delete_page_handler("create")
  end

  def delete_page_handler(action)
    registry = RecordingStudioApi.configuration.fetch_api(:public).resource_handler_registry
    store = registry.instance_variable_get(:@handlers)
    store.delete(["Page", action]) if store.respond_to?(:delete)
  end

  def strip_stored_fingerprints(memory)
    memory.entries.each_key do |key|
      stored = JSON.parse(memory.entries.fetch(key))
      stored.delete("fingerprint")
      memory.entries[key] = JSON.generate(stored)
    end
  end

  def with_memory_idempotency_store
    memory = MemoryIdempotencyRedis.new
    singleton = RecordingStudioApi::IdempotencyStore.singleton_class
    original = RecordingStudioApi::IdempotencyStore.method(:redis)
    singleton.define_method(:redis) { memory }
    yield memory
  ensure
    singleton.define_method(:redis, original) if original
  end

  def repeat_create(token, memory, argument: nil, header: nil)
    title = "Idem #{argument || header}"
    arguments = { type: "Page", parent_id: @root_recording.id, title: title }
    arguments[:idempotency_key] = argument if argument
    headers = header ? { "Idempotency-Key" => header } : {}
    before = RecordingStudio::Recording.where(recordable_type: "Page").count
    stored = memory.entries.size

    first = tool_payload(post_tool(token, "create", arguments, headers: headers))
    second = tool_payload(post_tool(token, "create", arguments, headers: headers))

    assert_equal first.fetch("id"), second.fetch("id")
    assert_equal title, second.fetch("title")
    assert_equal before + 1, RecordingStudio::Recording.where(recordable_type: "Page").count
    assert_equal stored + 1, memory.entries.size
  end

  def with_note_actions
    registry = RecordingStudioApi.configuration.fetch_api(:public).recordable_registry
    registrations = registry.instance_variable_get(:@registrations)
    previous = registrations["Folder"]
    @note_folder = record_child(Folder.create!(name: "Notes #{SecureRandom.hex(2)}"), parent: @root_recording)
    OneShotWorkspaceNote.reset!
    QuoteNote.reset!
    PeekNote.reset!
    register_note_surface
    yield
  ensure
    registrations["Folder"] = previous if registrations && previous
    clear_note_surface
    OneShotWorkspaceNote.reset!
    QuoteNote.reset!
    PeekNote.reset!
  end

  def register_note_surface
    RecordingStudioApi.register_recordable_type_api(
      "Folder",
      capability_actions: %i[add_note add_quote add_file peek_note]
    )
    register_note_action(:add_note, OneShotWorkspaceNote, creates: true)
    register_note_action(:add_quote, QuoteNote)
    register_note_action(:add_file, OneShotWorkspaceNote)
    RecordingStudioApi.register_capability_action(
      :peek_note,
      capability: :accessible,
      http_verb: :get,
      required_role: :view,
      handler: PeekNote
    )
  end

  def register_note_action(name, handler, creates: false)
    RecordingStudioApi.register_capability_action(
      name,
      capability: :accessible,
      http_verb: :post,
      required_role: :edit,
      creates: creates,
      input_contract: {
        fields: {
          token: { type: :string, required: false }
        }
      },
      handler: handler
    )
  end

  def clear_note_surface
    actions = RecordingStudioApi.configuration.action_registry.instance_variable_get(:@registrations)
    %w[add_note add_quote add_file peek_note].each { |name| actions&.delete(name) }
    handlers = RecordingStudioApi.configuration.fetch_api(:public)
                                  .resource_handler_registry.instance_variable_get(:@handlers)
    %w[add_note add_quote add_file peek_note].each { |name| handlers&.delete(["Folder", name]) }
  end

  def note_arguments(key, token:, action: "add_note")
    arguments = {
      type: "Folder",
      id: @note_folder.id,
      action: action,
      params: {}
    }
    arguments[:idempotency_key] = key if key
    arguments[:params][:token] = token if token
    arguments
  end

  def repeat_note(token, argument: nil, header: nil, params_key: nil)
    key = argument || header || params_key
    params = { token: "blob-#{key}" }
    params[:idempotency_key] = params_key if params_key
    arguments = note_arguments(argument, token: nil).merge(params: params)
    arguments[:idempotency_key] = argument if argument
    headers = header ? { "Idempotency-Key" => header } : {}
    before = page_count
    calls = OneShotWorkspaceNote.calls
    first = successful_tool(token, "capability_action", arguments, headers: headers)
    second = successful_tool(token, "capability_action", arguments, headers: headers)

    assert_equal first.fetch("id"), second.fetch("id"), key
    assert_equal before + 1, page_count
    assert_equal calls + 1, OneShotWorkspaceNote.calls
  end

  def successful_tool(token, name, arguments, headers: {})
    body = post_tool(token, name, arguments, headers: headers)
    assert_equal false, body.dig("result", "isError"), body
    tool_payload(body)
  end

  def page_count
    RecordingStudio::Recording.where(recordable_type: "Page").count
  end

  def grant_client_id(token)
    grant = RecordingStudioApi.access_grant_from_authorization_header(
      authorization_header: "Bearer #{token}",
      api: "public"
    )
    assert grant.success?, grant.error
    grant.value.api_client.id
  end

  def post_tool(token, name, arguments, headers: {})
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: arguments).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}", **headers)

    assert_response :success, response.body
    JSON.parse(response.body)
  end

  def call_tool(token, name, **arguments)
    post "/recording_studio_mcp",
         params: rpc("tools/call", name: name, arguments: arguments).to_json,
         headers: json_headers.merge("Authorization" => "Bearer #{token}")

    assert_response :success, response.body
    payload = JSON.parse(response.body)
    assert_equal false, payload.dig("result", "isError"), response.body
    tool_payload(payload)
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

  def issue_delegated_token(role: "view", user: @user, access_recording: @access_recording, manager: nil)
    approved = approve_delegated_oauth(
      oauth_client: @oauth_client,
      user: user,
      access_recording: access_recording,
      manager: manager,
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
    token = JSON.parse(response.body).fetch("access_token")
    assert token.start_with?("rsoauth_at_")

    grant = RecordingStudioApi.access_grant_from_authorization_header(
      authorization_header: "Bearer #{token}",
      api: "public"
    )
    assert grant.success?
    assert_kind_of RecordingStudioOauth::OauthClient, grant.value.api_client

    token
  end
end
