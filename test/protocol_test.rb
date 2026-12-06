# frozen_string_literal: true

require "test_helper"
require "logger"
require "json"

class ProtocolTest < Minitest::Test
  FakeGrant = Struct.new(:api_client)

  def setup
    @grant = FakeGrant.new(nil)
  end

  def test_a_session_receives_list_changed_after_its_tool_list_changes
    with_isolated_api_configuration do
      register_tree_type("Page")
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 1,
        protocol_version: "2026-07-28",
        access_grant: @grant
      )
      connection = RecordingStudioMcp::Connections.open(
        protocol_version: "2026-07-28",
        access_grant: @grant,
        subscription_id: 9
      )
      context.attach_connection(connection)
      list_message = { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" }

      RecordingStudioMcp::Protocol.handle(list_message, access_grant: @grant, request_context: context)
      assert_nil connection.shift_pending(timeout: 0)

      RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 3,
          "method" => "tools/call",
          "params" => { "name" => "describe", "arguments" => { "type" => "Page" } }
        },
        access_grant: @grant,
        request_context: context
      )
      assert_nil connection.shift_pending(timeout: 0)

      register_tree_type("Note")
      RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 4,
          "method" => "tools/call",
          "params" => { "name" => "describe", "arguments" => { "type" => "Page" } }
        },
        access_grant: @grant,
        request_context: context
      )
      notice = connection.shift_pending(timeout: 0)

      assert_equal "notifications/tools/list_changed", notice[:method]
      assert_equal 9, notice.dig(:params, :_meta, RecordingStudioMcp::Connection::SUBSCRIPTION_ID_META)
      assert_equal true, RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 5,
          "method" => "initialize",
          "params" => {
            "protocolVersion" => "2025-06-18",
            "capabilities" => {},
            "clientInfo" => { "name" => "test" }
          }
        },
        access_grant: @grant
      ).body.dig(:result, :capabilities, :tools, :listChanged)
    end
  end

  def test_tools_call_does_not_rebuild_definitions_when_nothing_changed
    with_isolated_api_configuration do
      register_tree_type("Page")
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 1,
        protocol_version: "2026-07-28",
        access_grant: @grant
      )
      connection = RecordingStudioMcp::Connections.open(
        protocol_version: "2026-07-28",
        access_grant: @grant,
        subscription_id: 9
      )
      context.attach_connection(connection)
      RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant,
        request_context: context
      )
      builds = 0
      RecordingStudioMcp::Tools.stub(:definitions, lambda { |**|
        builds += 1
        []
      }) do
        RecordingStudioMcp::Protocol.handle(
          {
            "jsonrpc" => "2.0",
            "id" => 3,
            "method" => "tools/call",
            "params" => { "name" => "describe", "arguments" => { "type" => "Page" } }
          },
          access_grant: @grant,
          request_context: context
        )
      end

      assert_equal 0, builds
      assert_nil connection.shift_pending(timeout: 0)
    end
  end

  def test_initialize_returns_tree_instructions_when_types_exist
    with_isolated_api_configuration do
      register_tree_type("Page")
      result = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "initialize",
          "params" => { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test" } }
        },
        access_grant: @grant
      )

      instructions = result.body.dig(:result, :instructions)
      assert_equal :ok, result.status
      assert_equal "2025-06-18", result.body.dig(:result, :protocolVersion)
      assert_equal true, result.body.dig(:result, :capabilities, :tools, :listChanged)
      assert_equal "recording-studio", result.body.dig(:result, :serverInfo, :name)
      assert_equal RecordingStudioMcp::VERSION, result.body.dig(:result, :serverInfo, :version)
      assert_includes instructions, "before you create."
      refute_includes instructions, "capability_action"
      assert_includes instructions, "meta.next_pagination_token"
      assert_includes instructions, "Use an OAuth Bearer token."
      refute_includes instructions, "If you only see named route tools"
    end
  end

  def test_initialize_returns_catalog_only_instructions
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        :ping,
        http_verb: :get,
        path: "ping",
        handler: ->(_context) { { ok: true } }
      )
      include_api_endpoints
      result = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "initialize",
          "params" => { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test" } }
        },
        access_grant: @grant
      )

      instructions = result.body.dig(:result, :instructions)
      assert_includes instructions, "Use an OAuth Bearer token."
      assert_includes instructions, "If you only see named route tools"
      assert_includes instructions, "One tool per named route. Path parameters are arguments."
      assert_includes instructions, "notifications/tools/list_changed"
      refute_includes instructions, "Call describe"
      refute_includes instructions, "generating UI"
    end
  end

  def test_tools_list_returns_tree_tools_when_types_exist
    with_isolated_api_configuration do
      register_tree_type("Page")
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant
      )

      names = result.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_equal %w[list show create update describe read_skill], names
    end
  end

  def test_tools_list_and_instructions_match_a_read_only_surface
    with_isolated_api_configuration do
      register_tree_type("SupportPage", operations: %i[index show])
      listed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant
      )
      initialized = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "initialize",
          "params" => { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test" } }
        },
        access_grant: @grant
      )

      names = listed.body.dig(:result, :tools).map { |tool| tool[:name] }
      instructions = initialized.body.dig(:result, :instructions)

      assert_equal %w[list show describe read_skill], names
      assert_includes instructions,
                      "Call describe for the type paragraph, included tools, skills via read_skill, relationships, " \
                      "allowed parents, writable fields, and available actions."
      refute_includes instructions, "before you create"
      refute_includes instructions, "before create"
      refute_includes instructions, "capability_action"
      refute_includes instructions, "not under attributes"
    end
  end

  def test_tools_list_returns_endpoint_tools_on_catalog_only_host
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        :ping,
        http_verb: :get,
        path: "ping",
        handler: ->(_context) { { ok: true } }
      )
      include_api_endpoints
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant
      )

      names = result.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_equal %w[describe read_skill ping], names
    end
  end

  def test_tools_list_uses_register_tool_name_for_an_endpoint_target
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        :show_current_identity,
        http_verb: :get,
        path: "current-identity",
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
      RecordingStudioMcp.register_server(:public, api: :public) { include_tools :show_current_workspace }
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant
      )

      names = result.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_includes names, "show_current_workspace"
      refute_includes names, "show_current_identity"
    end
  end

  def test_templates_list_rejects_a_cursor
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 31, "method" => "resources/templates/list", "params" => { "cursor" => "x" } },
      access_grant: @grant
    )

    assert_equal(-32_602, result.body.dig(:error, :code))
  end

  def test_unknown_method_is_method_not_found
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 3, "method" => "nope" },
      access_grant: @grant
    )

    assert_equal(-32_601, result.body.dig(:error, :code))
  end

  def test_parse_error
    result = RecordingStudioMcp::Protocol.handle("{", access_grant: @grant)

    assert_equal(-32_700, result.body.dig(:error, :code))
  end

  def test_unexpected_error_is_generic_internal_error
    leaking = Class.new(RecordingStudioMcp::Protocol) do
      def dispatch(_message)
        raise StandardError, "secret token xyz"
      end
    end
    log = StringIO.new
    logger = Logger.new(log)

    result = Rails.stub(:logger, logger) do
      leaking.new(access_grant: @grant).handle(
        { "jsonrpc" => "2.0", "id" => 9, "method" => "ping" }
      )
    end

    assert_equal(-32_603, result.body.dig(:error, :code))
    assert_equal "Internal error", result.body.dig(:error, :message)
    refute_includes result.body.to_json, "secret token xyz"
    refute_includes log.string, "secret token xyz"
    assert_includes log.string, "StandardError"
  end

  def test_initialized_notification_has_no_body
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "method" => "notifications/initialized" },
      access_grant: @grant
    )

    assert result.notification
    assert_nil result.body
  end

  def test_ping_returns_empty_result
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 4, "method" => "ping" },
      access_grant: @grant
    )

    assert_equal({}, result.body[:result])
  end

  def test_modern_ping_and_tools_call_include_result_type
    context = RecordingStudioMcp::RequestContext.new(
      request_id: 35,
      protocol_version: "2026-07-28",
      access_grant: @grant
    )
    ping = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 35, "method" => "ping" },
      access_grant: @grant,
      request_context: context
    )

    assert_equal "complete", ping.body.dig(:result, :resultType)
    refute ping.body[:result].key?(:ttlMs)
    assert_equal(
      { name: "recording-studio", version: RecordingStudioMcp::VERSION },
      ping.body.dig(:result, :_meta, "io.modelcontextprotocol/serverInfo")
    )

    stub_result = {
      content: [{ type: "text", text: "{}" }],
      structuredContent: {},
      isError: false
    }
    RecordingStudioMcp::Dispatcher.stub(:call, stub_result) do
      called = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 36,
          "method" => "tools/call",
          "params" => { "name" => "list", "arguments" => { "type" => "Workspace" } }
        },
        access_grant: @grant,
        request_context: context
      )

      refute called.body.dig(:result, :isError)
      assert_equal "complete", called.body.dig(:result, :resultType)
      refute called.body[:result].key?(:ttlMs)
    end
  end

  def test_tools_call_without_a_name_is_invalid_params
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 37, "method" => "tools/call", "params" => { "arguments" => {} } },
      access_grant: @grant
    )

    assert_equal(-32_602, result.body.dig(:error, :code))
    assert_equal "name is required", result.body.dig(:error, :message)
  end

  def test_invalid_request_without_jsonrpc
    result = RecordingStudioMcp::Protocol.handle(
      { "id" => 5, "method" => "ping" },
      access_grant: @grant
    )

    assert_equal(-32_600, result.body.dig(:error, :code))
  end

  def test_initialize_falls_back_to_default_protocol_version
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 6,
        "method" => "initialize",
        "params" => { "protocolVersion" => "1999-01-01" }
      },
      access_grant: @grant
    )

    assert_equal "2025-06-18", result.body.dig(:result, :protocolVersion)
  end

  def test_initialize_accepts_2026_07_28
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 9,
        "method" => "initialize",
        "params" => { "protocolVersion" => "2026-07-28" }
      },
      access_grant: @grant
    )

    assert_equal "2026-07-28", result.body.dig(:result, :protocolVersion)
    assert_nil result.session_id
  end

  def test_tools_list_works_without_a_session_after_modern_initialize
    with_isolated_api_configuration do
      register_tree_type("Page")
      initialized = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 27,
          "method" => "initialize",
          "params" => { "protocolVersion" => "2026-07-28" }
        },
        access_grant: @grant
      )
      listed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 28, "method" => "tools/list" },
        access_grant: @grant
      )

      assert_nil initialized.session_id
      names = listed.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_includes names, "list"
      assert_includes names, "describe"
    end
  end

  def test_initialize_accepts_2025_11_25_as_legacy
    context = RecordingStudioMcp::RequestContext.new(
      request_id: 26,
      protocol_version: "2025-11-25",
      access_grant: @grant
    )
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 26,
        "method" => "initialize",
        "params" => { "protocolVersion" => "2025-11-25" }
      },
      access_grant: @grant,
      request_context: context
    )

    assert_equal "2025-11-25", result.body.dig(:result, :protocolVersion)
    assert result.session_id.present?
  end

  def test_server_discover_returns_the_2026_07_28_discover_result
    with_isolated_api_configuration do
      register_tree_type("Page")
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 10, "method" => "server/discover" },
        access_grant: @grant
      )
      payload = result.body[:result]

      assert_equal :ok, result.status
      assert_equal "complete", payload[:resultType]
      assert_equal(
        %w[2025-03-26 2025-06-18 2025-11-25 2026-07-28],
        payload[:supportedVersions]
      )
      refute payload.key?(:protocolVersions)
      refute payload.key?(:serverInfo)
      assert_equal true, payload.dig(:capabilities, :tools, :listChanged)
      assert_equal({}, payload.dig(:capabilities, :resources))
      assert_equal({}, payload.dig(:capabilities, :extensions, "io.modelcontextprotocol/skills"))
      assert_includes payload[:instructions], "before you create."
      assert_equal 0, payload[:ttlMs]
      assert_equal "private", payload[:cacheScope]
      assert_equal(
        { name: "recording-studio", version: RecordingStudioMcp::VERSION },
        payload.dig(:_meta, "io.modelcontextprotocol/serverInfo")
      )
    end
  end

  def test_server_discover_advertises_resource_subscribe_when_events_are_registered
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 32, "method" => "server/discover" },
        access_grant: @grant
      )

      assert_equal true, result.body.dig(:result, :capabilities, :resources, :subscribe)
    end
  end

  def test_chatgpt_discover_then_tools_list
    with_isolated_api_configuration do
      register_tree_type("Page")
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 33,
        protocol_version: "2026-07-28",
        access_grant: @grant
      )
      envelope = {
        "io.modelcontextprotocol/protocolVersion" => "2026-07-28",
        "io.modelcontextprotocol/clientInfo" => { "name" => "openai-mcp", "version" => "0.0.1" },
        "io.modelcontextprotocol/clientCapabilities" => {
          "experimental" => { "openai/visibility" => {} },
          "extensions" => { "io.modelcontextprotocol/ui" => {} }
        }
      }

      discover = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 33,
          "method" => "server/discover",
          "params" => { "_meta" => envelope }
        },
        access_grant: @grant,
        request_context: context
      )
      listed = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 34,
          "method" => "tools/list",
          "params" => { "_meta" => envelope }
        },
        access_grant: @grant,
        request_context: context
      )

      names = listed.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_equal "complete", discover.body.dig(:result, :resultType)
      assert_equal true, discover.body.dig(:result, :capabilities, :tools, :listChanged)
      assert_equal %w[list show create update describe read_skill], names
      assert_equal "complete", listed.body.dig(:result, :resultType)
      assert_equal 0, listed.body.dig(:result, :ttlMs)
      assert_equal "private", listed.body.dig(:result, :cacheScope)
    end
  end

  def test_legacy_subscribe_requires_a_registered_event_and_session
    with_isolated_mcp_configuration do
      missing = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 11, "method" => "resources/subscribe", "params" => { "uri" => "recording://1" } },
        access_grant: @grant
      )
      assert_equal(-32_601, missing.body.dig(:error, :code))

      RecordingStudioMcp.register_event("recording updated")
      grant = Object.new
      grant.define_singleton_method(:accessible_recordings) do
        Object.new.tap do |scope|
          scope.define_singleton_method(:find_by) { |*| Object.new }
        end
      end
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 12,
        protocol_version: "2025-06-18",
        access_grant: grant
      )
      no_session = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 12, "method" => "resources/subscribe", "params" => { "uri" => "recording://1" } },
        access_grant: grant,
        request_context: context
      )
      assert_equal(-32_602, no_session.body.dig(:error, :code))
      assert_equal "No listening session", no_session.body.dig(:error, :message)
    end
  end

  def test_modern_listen_opens_a_stream_for_accessible_uris
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      grant = Object.new
      grant.define_singleton_method(:accessible_recordings) do
        Object.new.tap do |scope|
          scope.define_singleton_method(:find_by) { |id:| id.to_s == "5" ? Object.new : nil }
        end
      end
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 13,
        protocol_version: "2026-07-28",
        access_grant: grant
      )
      result = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 13,
          "method" => "subscriptions/listen",
          "params" => { "notifications" => { "resourceSubscriptions" => %w[recording://5 recording://9] } }
        },
        access_grant: grant,
        request_context: context
      )

      assert result.listen
      assert_equal ["recording://5"], result.listen_connection.subscribed_uris
      assert_equal 13, result.listen_connection.subscription_id
    end
  end

  def test_legacy_initialize_opens_a_session_when_context_is_present
    context = RecordingStudioMcp::RequestContext.new(
      request_id: 15,
      protocol_version: "2025-06-18",
      access_grant: @grant
    )
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 15,
        "method" => "initialize",
        "params" => { "protocolVersion" => "2025-06-18" }
      },
      access_grant: @grant,
      request_context: context
    )

    assert result.session_id.present?
    assert_same context.connection, RecordingStudioMcp::Connections.fetch(result.session_id)
  end

  def test_resources_list_read_subscribe_and_unsubscribe
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      recording = Struct.new(:id, :recordable_type, :recordable, :parent_recording_id, :root_recording_id)
                        .new(8, "Page", Struct.new(:title).new("Listed"), nil, 1)
      scope = Object.new
      scope.define_singleton_method(:includes) { |_| scope }
      scope.define_singleton_method(:order) { |_| [recording] }
      scope.define_singleton_method(:find_by) { |id:| recording if id.to_s == "8" }
      grant = Object.new
      grant.define_singleton_method(:accessible_recordings) { scope }
      grant.define_singleton_method(:api_client) { nil }

      listed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 16, "method" => "resources/list" },
        access_grant: grant
      )
      assert_equal "recording://8", listed.body.dig(:result, :resources, 0, :uri)

      bad_list = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 17, "method" => "resources/list", "params" => { "cursor" => "x" } },
        access_grant: grant
      )
      assert_equal(-32_602, bad_list.body.dig(:error, :code))

      read = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 18, "method" => "resources/read", "params" => { "uri" => "recording://8" } },
        access_grant: grant
      )
      assert_includes read.body.dig(:result, :contents, 0, :text), "Listed"

      missing = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 19, "method" => "resources/read", "params" => { "uri" => "recording://404" } },
        access_grant: grant
      )
      assert_equal(-32_002, missing.body.dig(:error, :code))

      modern_context = RecordingStudioMcp::RequestContext.new(
        request_id: 27,
        protocol_version: "2026-07-28",
        access_grant: grant
      )
      modern_missing = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 27, "method" => "resources/read", "params" => { "uri" => "recording://404" } },
        access_grant: grant,
        request_context: modern_context
      )
      assert_equal(-32_602, modern_missing.body.dig(:error, :code))

      templates = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 28, "method" => "resources/templates/list" },
        access_grant: grant
      )
      template = templates.body.dig(:result, :resourceTemplates, 0)
      assert_equal "recording://{id}", template[:uriTemplate]
      assert_equal "Recording", template[:name]
      assert_equal "application/json", template[:mimeType]
      refute templates.body[:result].key?(:resultType)

      modern_list = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 29, "method" => "resources/list" },
        access_grant: grant,
        request_context: modern_context
      )
      assert_equal "complete", modern_list.body.dig(:result, :resultType)
      assert_equal 0, modern_list.body.dig(:result, :ttlMs)
      assert_equal "private", modern_list.body.dig(:result, :cacheScope)

      invalid = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 20, "method" => "resources/read", "params" => { "uri" => "nope" } },
        access_grant: grant
      )
      assert_equal(-32_602, invalid.body.dig(:error, :code))

      context = RecordingStudioMcp::RequestContext.new(
        request_id: 21,
        protocol_version: "2025-06-18",
        access_grant: grant
      )
      opened = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
      context.attach_connection(opened)

      unknown_subscribe = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 30, "method" => "resources/subscribe",
          "params" => { "uri" => "recording://404" } },
        access_grant: grant,
        request_context: context
      )
      assert_equal(-32_002, unknown_subscribe.body.dig(:error, :code))
      assert_equal "Resource not found", unknown_subscribe.body.dig(:error, :message)

      subscribed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 21, "method" => "resources/subscribe", "params" => { "uri" => "recording://8" } },
        access_grant: grant,
        request_context: context
      )
      assert_equal({}, subscribed.body[:result])
      assert opened.subscribed?("recording://8")

      unsubscribed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 22, "method" => "resources/unsubscribe",
          "params" => { "uri" => "recording://8" } },
        access_grant: grant,
        request_context: context
      )
      assert_equal({}, unsubscribed.body[:result])
      refute opened.subscribed?("recording://8")
    end
  end

  def test_listen_and_unsubscribe_are_hidden_until_events_are_registered
    with_isolated_mcp_configuration do
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 23,
        protocol_version: "2026-07-28",
        access_grant: @grant
      )
      listen = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 23, "method" => "subscriptions/listen" },
        access_grant: @grant,
        request_context: context
      )
      assert_equal(-32_601, listen.body.dig(:error, :code))

      RecordingStudioMcp.register_event("recording updated")
      legacy = RecordingStudioMcp::RequestContext.new(
        request_id: 24,
        protocol_version: "2025-06-18",
        access_grant: @grant
      )
      listen_legacy = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 24, "method" => "subscriptions/listen" },
        access_grant: @grant,
        request_context: legacy
      )
      assert_equal(-32_601, listen_legacy.body.dig(:error, :code))

      no_session = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 25, "method" => "resources/unsubscribe",
          "params" => { "uri" => "recording://1" } },
        access_grant: @grant,
        request_context: legacy
      )
      assert_equal(-32_602, no_session.body.dig(:error, :code))
    end
  end

  def test_modern_clients_do_not_get_resources_subscribe
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      context = RecordingStudioMcp::RequestContext.new(
        request_id: 14,
        protocol_version: "2026-07-28",
        access_grant: @grant
      )
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 14, "method" => "resources/subscribe", "params" => { "uri" => "recording://1" } },
        access_grant: @grant,
        request_context: context
      )

      assert_equal(-32_601, result.body.dig(:error, :code))
    end
  end

  def test_tools_call_passes_idempotency_key
    captured = nil
    RecordingStudioMcp::Dispatcher.stub(:call, lambda { |**kwargs|
      captured = kwargs
      { content: [{ type: "text", text: "{}" }], structuredContent: {}, isError: false }
    }) do
      RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 8,
          "method" => "tools/call",
          "params" => { "name" => "create", "arguments" => { "type" => "Page", "title" => "Hi" } }
        },
        access_grant: @grant,
        idempotency_key: "create-1"
      )
    end

    assert_equal "create-1", captured[:idempotency_key]
  end

  def test_tools_call_passes_request_context
    captured = nil
    context = RecordingStudioMcp::RequestContext.new(
      request_id: 8,
      protocol_version: "2025-06-18",
      access_grant: @grant,
      progress_token: "tok"
    )
    RecordingStudioMcp::Dispatcher.stub(:call, lambda { |**kwargs|
      captured = kwargs
      { content: [{ type: "text", text: "{}" }], structuredContent: {}, isError: false }
    }) do
      RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 8,
          "method" => "tools/call",
          "params" => { "name" => "list", "arguments" => { "type" => "Page" } }
        },
        access_grant: @grant,
        request_context: context
      )
    end

    assert_same context, captured[:request_context]
  end

  def test_tools_call_dispatches
    stub_result = {
      content: [{ type: "text", text: "{}" }],
      structuredContent: {},
      isError: false
    }
    RecordingStudioMcp::Dispatcher.stub(:call, stub_result) do
      result = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 7,
          "method" => "tools/call",
          "params" => { "name" => "list", "arguments" => { "type" => "Workspace" } }
        },
        access_grant: @grant
      )

      refute result.body.dig(:result, :isError)
    end
  end

  def test_tools_call_rejects_non_object_params
    [[], 4].each do |params|
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 9, "method" => "tools/call", "params" => params },
        access_grant: @grant
      )

      assert_equal RecordingStudioMcp::Protocol::INVALID_PARAMS, result.body.dig(:error, :code)
      refute_includes result.body.dig(:error, :message), "undefined method"
    end
  end

  def test_tools_call_rejects_non_object_arguments
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 10,
        "method" => "tools/call",
        "params" => { "name" => "list", "arguments" => [1] }
      },
      access_grant: @grant
    )

    assert_equal RecordingStudioMcp::Protocol::INVALID_PARAMS, result.body.dig(:error, :code)
  end

  def test_show_only_omits_list
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[show])
      assert_equal %w[show describe read_skill], tool_names_for(@grant)
    end
  end

  def test_index_only_omits_show
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[index])
      assert_equal %w[list describe read_skill], tool_names_for(@grant)
    end
  end

  def test_colliding_endpoint_name_does_not_fail_tools_list
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[index])
      RecordingStudioApi.register_endpoint(
        :list,
        http_verb: :get,
        path: "custom-list",
        handler: ->(_context) { { ok: true } }
      )
      include_api_endpoints(tree: true)
      result = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
        access_grant: @grant
      )

      assert_nil result.body[:error]
      names = result.body.dig(:result, :tools).map { |tool| tool[:name] }
      assert_equal %w[list describe read_skill], names
    end
  end

  def test_actor_required_is_a_tool_error_not_internal
    result = protocol_create_raising(RecordingStudio::ActorRequired.new("actor is required for RecordingStudio writes"))

    assert_nil result.body[:error]
    assert_equal true, result.body.dig(:result, :isError)
    assert_includes result.body.dig(:result, :content, 0, :text), "actor is required"
  end

  def test_invalid_parent_is_a_tool_error_not_internal
    result = protocol_create_raising(RecordingStudio::InvalidParent.new("Page cannot be recorded under Folder"))

    assert_nil result.body[:error]
    assert_equal true, result.body.dig(:result, :isError)
    assert_equal mcp_tool_error_text("Page cannot be recorded under Folder"),
                 result.body.dig(:result, :content, 0, :text)
  end

  def test_tools_list_is_the_same_for_view_edit_and_admin
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[index show create update destroy])
      RecordingStudioApi.register_resource_handler("Page", :index, handler: ->(_) { { json: { records: [] } } })
      RecordingStudioApi.register_resource_handler("Page", :create, handler: ->(_) { { json: { id: "1" } } })

      view = role_grant(:view)
      edit = role_grant(:edit)
      admin = role_grant(:admin)
      listed = %w[list show create update delete describe read_skill]

      assert_equal listed, tool_names_for(view)
      assert_equal listed, tool_names_for(edit)
      assert_equal listed, tool_names_for(admin)
      view_instructions = initialize_instructions(view)
      assert_includes view_instructions, "before you create."
      assert_includes initialize_instructions(admin), "before you create."
      refute call_tool(view, "list").body.dig(:result, :isError)
      refute call_tool(admin, "create").body.dig(:result, :isError)
    end
  end

  def test_over_role_tools_call_returns_the_api_authorization_error
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[index show update])
      RecordingStudioApi.register_resource_handler("Page", :update, handler: ->(_) { { json: { id: "1" } } })
      message = RecordingStudioApi::AuthorizationError.for_required_role(:edit)
      grant = role_grant(:view)
      recording = Struct.new(:id, :recordable_type).new("page-1", "Page")
      relation = Struct.new(:recording) do
        def find_by(id:)
          recording if recording&.id.to_s == id.to_s
        end
      end.new(recording)
      grant.define_singleton_method(:accessible_recordings) { |**| relation }
      grant.define_singleton_method(:scope_recording) { recording }
      grant.define_singleton_method(:authorize!) do |recording:, role:, include_trashed: false|
        _ = [recording, include_trashed]
        raise RecordingStudioApi::AuthorizationError, RecordingStudioApi::AuthorizationError.for_required_role(role)
      end

      result = call_tool(grant, "update")

      assert_equal true, result.body.dig(:result, :isError)
      assert_equal mcp_tool_error_text(message), result.body.dig(:result, :content, 0, :text)
      refute_includes result.body.dig(:result, :content, 0, :text), "Unknown tool"
      refute_includes result.body.dig(:result, :content, 0, :text), "not found"
    end
  end

  def protocol_create_raising(error)
    with_isolated_api_configuration do
      register_tree_type("Page", operations: %i[index show create])
      RecordingStudioApi.register_resource_handler("Page", :create, handler: ->(_) { raise error })
      call_tool(role_grant(:admin), "create")
    end
  end

  def initialize_instructions(grant)
    result = RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 1,
        "method" => "initialize",
        "params" => { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test" } }
      },
      access_grant: grant
    )
    result.body.dig(:result, :instructions)
  end

  def tool_names_for(grant)
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
      access_grant: grant
    )
    result.body.dig(:result, :tools).map { |tool| tool[:name] }
  end

  def call_tool(grant, name, type = "Page")
    arguments = { "type" => type }
    arguments["parent_id"] = "workspace-1" if name == "create"
    arguments["id"] = "page-1" if name == "update"
    arguments["title"] = "Hi" if name == "update"
    RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => { "name" => name, "arguments" => arguments }
      },
      access_grant: grant
    )
  end
end
