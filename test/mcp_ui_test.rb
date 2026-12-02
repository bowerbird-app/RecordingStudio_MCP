# frozen_string_literal: true

require "test_helper"
require_relative "mcp_ui_support"

class McpUiTest < Minitest::Test
  FakeGrant = Struct.new(:api_client, :credential, :access_recording, :root_recording, :accessible_recordings,
                         keyword_init: true) do
    def scope_recording
      access_recording.respond_to?(:parent_recording) ? access_recording.parent_recording : root_recording
    end

    def authorize!(**)
      nil
    end
  end
  FakeClient = Struct.new(:api_key)

  def setup
    McpUiSupport.install_fake_mcp_ui
    McpUiSupport::FakeUi.reset!
    RecordingStudioMcp::McpUi.reset_content_digests!
    @grant = FakeGrant.new(api_client: FakeClient.new("public"), accessible_recordings: [])
  end

  def teardown
    McpUiSupport.remove_fake_mcp_ui
    super
  end

  def test_endpoint_tool_meta_is_present_only_when_ui_and_widget_exist
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      RecordingStudioApi.register_endpoint(
        :ping,
        http_verb: :get,
        path: "ping",
        handler: ->(_context) { { ok: true } }
      )
      include_api_endpoints

      tools = RecordingStudioMcp::Tools.definitions
      ping = tools.find { |tool| tool[:name] == "ping" }
      refute ping.key?(:_meta)
      edit = tools.find { |tool| tool[:name] == "presskits.edit" }
      refute edit.key?(:_meta)

      McpUiSupport::FakeUi.register("presskits.editor")
      tools = RecordingStudioMcp::Tools.definitions
      edit = tools.find { |tool| tool[:name] == "presskits.edit" }
      uri = edit.dig(:_meta, :ui, :resourceUri)
      assert_match(%r{\Aui://presskits/editor\?v=[0-9a-f]{12}\z}, uri)
      ping = tools.find { |tool| tool[:name] == "ping" }
      refute ping.key?(:_meta)
    end
  end

  def test_file_params_merge_with_ui_meta
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor",
        openapi: { "x-mcp-file-params": ["cover_file"] }
      )
      McpUiSupport::FakeUi.register("presskits.editor")
      include_api_endpoints

      edit = RecordingStudioMcp::Tools.definitions.find { |tool| tool[:name] == "presskits.edit" }

      assert_match(%r{\Aui://presskits/editor\?v=}, edit.dig(:_meta, :ui, :resourceUri))
      assert_equal ["cover_file"], edit.dig(:_meta, "openai/fileParams")
    end
  end

  def test_tools_list_succeeds_with_tree_tools_and_ui_endpoint
    with_isolated_api_configuration do
      register_tree_type("Page")
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      McpUiSupport::FakeUi.register("presskits.editor")
      include_api_endpoints(tree: true)

      tools = RecordingStudioMcp::Tools.definitions
      list = tools.find { |tool| tool[:name] == "list" }
      refute_nil list
      refute list.key?(:_meta)
      edit = tools.find { |tool| tool[:name] == "presskits.edit" }
      assert_match(%r{\Aui://presskits/editor\?v=}, edit.dig(:_meta, :ui, :resourceUri))
    end
  end

  def test_resource_uri_digest_changes_when_packaged_html_changes
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      McpUiSupport::FakeUi.register("presskits.editor")

      first = RecordingStudioMcp::McpUi.resource_uri_for(action_name: "presskits.edit", api: :public)
      McpUiSupport::FakeUi.html_extra = "changed"
      RecordingStudioMcp::McpUi.reset_content_digests!
      second = RecordingStudioMcp::McpUi.resource_uri_for(action_name: "presskits.edit", api: :public)

      assert_includes first, "?v="
      assert_includes second, "?v="
      refute_equal first, second
    end
  end

  def test_resources_list_and_read_ui_and_hide_unauthorized
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      McpUiSupport::FakeUi.register("presskits.editor")
      McpUiSupport::FakeUi.register("secret.editor")
      include_api_endpoints

      listed = RecordingStudioMcp::Resources.list(access_grant: @grant)
      listed_uri = listed.payload[:resources].map { |entry| entry[:uri] }.find { |uri| uri.start_with?("ui://") }
      assert_match(%r{\Aui://presskits/editor\?v=[0-9a-f]{12}\z}, listed_uri)
      assert_equal "text/html;profile=mcp-app", listed.payload[:resources].find { |entry|
        entry[:uri] == listed_uri
      }[:mimeType]

      edit = RecordingStudioMcp::Tools.definitions.find { |tool| tool[:name] == "presskits.edit" }
      tool_uri = edit.dig(:_meta, :ui, :resourceUri)
      assert_equal listed_uri, tool_uri

      versioned = RecordingStudioMcp::Resources.read(access_grant: @grant, uri: listed_uri)
      versioned_content = versioned.payload[:contents].first
      assert_equal listed_uri, versioned_content[:uri]
      assert_equal "text/html;profile=mcp-app", versioned_content[:mimeType]
      assert_includes versioned_content[:text], "presskits.editor"
      assert versioned_content.dig(:_meta, :ui, :csp)

      bare = RecordingStudioMcp::Resources.read(access_grant: @grant, uri: "ui://presskits/editor")
      bare_content = bare.payload[:contents].first
      assert_equal "ui://presskits/editor", bare_content[:uri]
      assert_includes bare_content[:text], "presskits.editor"

      hidden = RecordingStudioMcp::Resources.read(access_grant: @grant, uri: "ui://secret/editor")
      assert_instance_of RecordingStudioMcp::Resources::NotFound, hidden
      refute RecordingStudioMcp::Resources.accessible?(@grant, "ui://secret/editor")
    end
  end

  def test_ui_resources_are_on_the_first_page_only
    previous_page_size = RecordingStudioMcp.configuration.resources_page_size

    with_isolated_api_configuration do
      RecordingStudioMcp.configuration.resources_page_size = 1
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      McpUiSupport::FakeUi.register("presskits.editor")
      ids = %w[00000000-0000-4000-8000-000000000001 00000000-0000-4000-8000-000000000002]
      recordings = ids.map do |id|
        Struct.new(:id, :recordable_type, :recordable, :parent_recording_id, :root_recording_id)
              .new(id, "Page", Struct.new(:title).new(id), nil, ids.first)
      end
      grant = FakeGrant.new(api_client: FakeClient.new("public"), accessible_recordings: recordings)

      first = RecordingStudioMcp::Resources.list(access_grant: grant)
      second = RecordingStudioMcp::Resources.list(access_grant: grant, cursor: first.payload[:nextCursor])

      assert(first.payload[:resources].any? { |entry| entry[:uri].start_with?("ui://") })
      assert_equal "recording://#{ids.first}", first.payload[:resources].first[:uri]
      refute(second.payload[:resources].any? { |entry| entry[:uri].start_with?("ui://") })
      second_uris = second.payload[:resources].map { |entry| entry[:uri] }
      assert_equal ["recording://#{ids.last}"], second_uris
      refute second.payload.key?(:nextCursor)
    end
  ensure
    RecordingStudioMcp.configuration.resources_page_size = previous_page_size
  end

  def test_without_mcp_ui_tools_and_resources_stay_unchanged
    McpUiSupport.remove_fake_mcp_ui
    refute RecordingStudioMcp::McpUi.loaded?

    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        "presskits.edit",
        http_verb: :patch,
        path: "presskits/:id",
        scope_id: false,
        required_role: :edit,
        handler: ->(_context) { { id: "1" } },
        ui: "presskits.editor"
      )
      include_api_endpoints

      tool = RecordingStudioMcp::Tools.definitions.find { |entry| entry[:name] == "presskits.edit" }
      refute tool.key?(:_meta)

      listed = RecordingStudioMcp::Resources.list(access_grant: @grant)
      refute(listed.payload[:resources].any? { |entry| entry[:uri].to_s.start_with?("ui://") })

      answer = RecordingStudioMcp::Resources.read(access_grant: @grant, uri: "ui://presskits/editor")
      assert_instance_of RecordingStudioMcp::Resources::InvalidParams, answer
    end
  end

  def test_registered_typed_tool_gets_ui_meta_without_raising
    with_isolated_api_configuration do
      RecordingStudioApi.register_capability_action(
        :clear_embargo,
        capability: :accessible,
        handler: ->(_context) { { json: { ok: true } } },
        ui: "presskits.clear_embargo"
      )
      clear_embargo = RecordingStudioMcp.tool_name("PressKit", :clear_embargo)
      register_tree_type("PressKit", operations: %i[index show], capability_actions: %i[clear_embargo])
      RecordingStudioMcp.register_tool(
        name: clear_embargo,
        type: "PressKit",
        action: :clear_embargo,
        title: "Clear embargo",
        description: "Clear the embargo.",
        input: {},
        output: "ok"
      )
      ensure_tree_server(:public, extra_tools: [clear_embargo])
      McpUiSupport::FakeUi.register("presskits.clear_embargo")

      tools = RecordingStudioMcp::ToolSurface.for(api: :public).tool_definitions
      tool = tools.find { |entry| entry[:name] == clear_embargo }

      refute_nil tool
      assert_match(%r{\Aui://presskits/clear_embargo\?v=}, tool.dig(:_meta, :ui, :resourceUri))
    end
  end

  def test_renamed_capability_tool_gets_action_ui_meta
    with_isolated_api_configuration do
      RecordingStudioApi.register_capability_action(
        :edit_section,
        capability: :accessible,
        handler: ->(_context) { { json: { ok: true } } },
        ui: "kit_sections.edit"
      )
      register_tree_type("KitSection", operations: %i[index show], capability_actions: %i[edit_section])
      RecordingStudioMcp.register_tool(
        name: "kit_section_edit",
        type: "KitSection",
        action: :edit_section,
        title: "Edit kit section",
        description: "Edit this kit section.",
        input: {},
        output: "the section"
      )
      ensure_tree_server(:public, extra_tools: ["kit_section_edit"])
      McpUiSupport::FakeUi.register("kit_sections.edit")

      tools = RecordingStudioMcp::ToolSurface.for(api: :public).tool_definitions
      tool = tools.find { |entry| entry[:name] == "kit_section_edit" }

      refute_nil tool
      assert_match(%r{\Aui://kit_sections/edit\?v=}, tool.dig(:_meta, :ui, :resourceUri))
    end
  end

  def test_named_crud_tools_get_ui_meta_when_operations_register_ui
    with_isolated_api_configuration do
      register_tree_type(
        "PressKit",
        operations: {
          show: { ui: "presskits.show" },
          create: { ui: "presskits.create" },
          update: { ui: "presskits.update" }
        }
      )
      RecordingStudioApi.register_default_resource_actions!(api: :public)
      %i[show create update].each do |operation|
        name = RecordingStudioMcp.tool_name("PressKit", operation)
        RecordingStudioMcp.register_tool(
          name: name,
          type: "PressKit",
          operation: operation,
          title: "#{operation.to_s.capitalize} press kit",
          description: "#{operation.to_s.capitalize} a press kit.",
          input: {},
          output: "the kit"
        )
      end
      ensure_tree_server(
        :public,
        extra_tools: %i[show create update].map { |operation| RecordingStudioMcp.tool_name("PressKit", operation) }
      )
      McpUiSupport::FakeUi.register("presskits.show")
      McpUiSupport::FakeUi.register("presskits.create")
      McpUiSupport::FakeUi.register("presskits.update")

      tools = RecordingStudioMcp::ToolSurface.for(api: :public).tool_definitions
      show = tools.find { |entry| entry[:name] == RecordingStudioMcp.tool_name("PressKit", :show) }
      create = tools.find { |entry| entry[:name] == RecordingStudioMcp.tool_name("PressKit", :create) }
      update = tools.find { |entry| entry[:name] == RecordingStudioMcp.tool_name("PressKit", :update) }

      assert_match(%r{\Aui://presskits/show\?v=}, show.dig(:_meta, :ui, :resourceUri))
      assert_match(%r{\Aui://presskits/create\?v=}, create.dig(:_meta, :ui, :resourceUri))
      assert_match(%r{\Aui://presskits/update\?v=}, update.dig(:_meta, :ui, :resourceUri))
    end
  end

  def test_named_crud_tool_without_operation_ui_has_no_meta
    with_isolated_api_configuration do
      register_tree_type("PressKit", operations: %i[show create update])
      RecordingStudioApi.register_default_resource_actions!(api: :public)
      name = RecordingStudioMcp.tool_name("PressKit", :show)
      RecordingStudioMcp.register_tool(
        name: name,
        type: "PressKit",
        operation: :show,
        title: "Show press kit",
        description: "Show a press kit.",
        input: {},
        output: "the kit"
      )
      ensure_tree_server(:public, extra_tools: [name])
      McpUiSupport::FakeUi.register("presskits.show")

      tool = RecordingStudioMcp::ToolSurface.for(api: :public).tool_definitions.find { |entry| entry[:name] == name }

      refute_nil tool
      refute tool.key?(:_meta)
    end
  end

  def test_normal_tools_call_is_unchanged
    with_isolated_api_configuration do
      RecordingStudioApi.register_endpoint(
        :ping,
        http_verb: :get,
        path: "ping",
        handler: ->(_context) { { ok: true } },
        ui: "status.ping"
      )
      McpUiSupport::FakeUi.register("status.ping")
      include_api_endpoints

      answer = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "tools/call",
          "params" => { "name" => "ping", "arguments" => {} }
        },
        access_grant: @grant
      )
      result = answer.body.fetch(:result)
      refute result[:isError]
      assert_equal true, result.dig(:structuredContent, "ok")
    end
  end
end
