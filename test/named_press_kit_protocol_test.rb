# frozen_string_literal: true

require "test_helper"
require_relative "support/mcp_test_kits"

class NamedPressKitProtocolTest < Minitest::Test
  PRESS_KIT = "McpTestKits::Kit"

  FakeRecording = Struct.new(:id, :recordable_type)
  FakeRelation = Struct.new(:recording) do
    def find_by(id:)
      recording if recording&.id.to_s == id.to_s
    end
  end

  def test_tools_call_resolves_a_namespaced_type_through_the_public_name_catalog
    with_press_kit_surface do
      result = call_tool("create", type: "PressKit", parent_id: "center-1", title: "Kit")
      rejected = call_tool("create", type: PRESS_KIT, parent_id: "center-1", title: "Kit")

      refute result[:isError], result.dig(:content, 0, :text)
      assert_equal "kit-1", result.dig(:structuredContent, "id")
      assert rejected[:isError]
      assert_includes rejected.dig(:content, 0, :text), "Unknown type McpTestKits::Kit"
      refute_includes rejected.dig(:content, 0, :text).to_s.split("Allowed types:").last.to_s,
                      "McpTestKits::Kit"
    end
  end

  def test_named_create_and_show_resolve_the_class_name_through_the_public_name
    with_press_kit_surface(named_operations: true) do
      created = call_tool(RecordingStudioMcp.tool_name(PRESS_KIT, :create), parent_id: "center-1", title: "Kit")
      shown = call_tool(RecordingStudioMcp.tool_name(PRESS_KIT, :show), id: "kit-1")
      generic_class_name = call_tool("create", type: PRESS_KIT, parent_id: "center-1", title: "Kit")

      refute created[:isError], created.dig(:content, 0, :text)
      assert_equal "kit-1", created.dig(:structuredContent, "id")
      refute shown[:isError], shown.dig(:content, 0, :text)
      assert_equal "kit-1", shown.dig(:structuredContent, "id")
      assert generic_class_name[:isError]
      assert_includes generic_class_name.dig(:content, 0, :text), "Unknown type McpTestKits::Kit"
    end
  end

  def test_named_action_schema_keeps_id_and_section_type
    with_press_kit_surface do
      tool = listed_tool(RecordingStudioMcp.tool_name(PRESS_KIT, :create_section))
      schema = tool.fetch(:inputSchema)
      properties = schema.fetch(:properties)

      assert_includes schema.fetch(:required), "id"
      assert_includes schema.fetch(:required), "type"
      assert properties.key?(:id)
      assert properties.key?(:type)
      assert properties.key?(:content_type)
      assert_includes tool[:description], "type"
      refute_includes properties.fetch(:type).fetch(:description).to_s, "Access"
    end
  end

  def test_named_action_reads_root_fields_and_still_accepts_params
    with_press_kit_surface do
      root = call_tool(
        RecordingStudioMcp.tool_name(PRESS_KIT, :create_section),
        id: "kit-1",
        type: "Text",
        content_type: "body"
      )
      nested = call_tool(
        RecordingStudioMcp.tool_name(PRESS_KIT, :create_section),
        id: "kit-1",
        params: { type: "Quote", content_type: "pull" }
      )

      refute root[:isError], root.dig(:content, 0, :text)
      refute nested[:isError], nested.dig(:content, 0, :text)
      assert_equal "Text", root.dig(:structuredContent, "section_type")
      assert_equal "body", root.dig(:structuredContent, "content_type")
      assert_equal "Quote", nested.dig(:structuredContent, "section_type")
      assert_equal "pull", nested.dig(:structuredContent, "content_type")
    end
  end

  def test_named_action_root_fields_override_params
    with_press_kit_surface do
      clash = call_tool(
        RecordingStudioMcp.tool_name(PRESS_KIT, :create_section),
        id: "kit-1",
        type: "Text",
        content_type: "body",
        params: { type: "Quote", content_type: "pull" }
      )

      refute clash[:isError], clash.dig(:content, 0, :text)
      assert_equal "Text", clash.dig(:structuredContent, "section_type")
      assert_equal "body", clash.dig(:structuredContent, "content_type")
    end
  end

  def test_create_requires_parent_id_when_the_type_is_not_a_root
    with_press_kit_surface do
      created = call_tool("create", type: "PressKit", parent_id: "center-1", title: "Kit")
      schema = listed_tool("create").fetch(:inputSchema)
      clause = schema.fetch(:allOf).find { |entry| entry.dig(:if, :properties, :type, :const) == "PressKit" }
      action = listed_tool("capability_action")

      refute created[:isError], created.dig(:content, 0, :text)
      assert_includes clause.dig(:then, :required), "parent_id"
      assert_includes action[:description], "Root fields override params"
    end
  end

  def test_create_without_parent_id_raises_the_api_error
    with_press_kit_surface(custom_create: false) do
      missing = call_tool("create", type: "PressKit", title: "Kit")

      assert missing[:isError]
      text = missing.dig(:content, 0, :text)
      assert_includes text, "parent_id is required for PressKit"
      assert text.end_with?("Send a support ticket about this problem?")
    end
  end

  def test_blank_parent_id_on_named_create_returns_the_api_message
    with_press_kit_surface(custom_create: false, named_operations: true) do
      missing = call_tool(RecordingStudioMcp.tool_name(PRESS_KIT, :create), parent_id: "", title: "Kit")
      text = missing.dig(:content, 0, :text)

      assert missing[:isError]
      assert_includes text, "parent_id is required for PressKit"
      refute_equal "parent_id is required", text
      assert text.end_with?("Send a support ticket about this problem?")
    end
  end

  def test_named_create_parent_id_names_the_allowed_parent
    with_press_kit_surface(named_operations: true) do
      register_tree_type(
        "McpTestKits::Center",
        operations: %i[show],
        public_name: "PressCenter",
        description: "A press center."
      )
      description = listed_tool(RecordingStudioMcp.tool_name(PRESS_KIT, :create)).dig(
        :inputSchema, :properties, :parent_id, :description
      )

      assert_equal "Id of the PressCenter this PressKit goes in.", description
      refute_includes description, "blank value"
    end
  end

  def test_named_show_of_a_different_in_scope_type_names_the_tool
    with_press_kit_surface(named_operations: true) do
      register_tree_type("KitSection", operations: %i[show], public_name: "KitSection", description: "A section.")
      RecordingStudioApi.register_resource_handler("KitSection", :show, handler: ->(_) { { json: {} } })
      RecordingStudioMcp.register_tool(
        name: "kit_section_show",
        type: "KitSection",
        operation: :show,
        title: "Show kit section",
        description: "Show a kit section.",
        input: {},
        output: "the section"
      )
      ensure_tree_server(:public, extra_tools: ["kit_section_show"])
      section = FakeRecording.new("sec-1", "KitSection")
      hidden = FakeRecording.new("hid-1", "HiddenNote")
      records = { "sec-1" => section, "hid-1" => hidden }
      relation = Object.new
      relation.define_singleton_method(:find_by) { |id:| records[id.to_s] }
      @grant.define_singleton_method(:accessible_recordings) { |**| relation }
      show = RecordingStudioMcp.tool_name(PRESS_KIT, :show)

      missing = call_tool(show, id: "missing")
      wrong = call_tool(show, id: "sec-1")
      outside = call_tool(show, id: "hid-1")

      assert_equal mcp_tool_error_text("Resource was not found in this API scope"), missing.dig(:content, 0, :text)
      assert wrong[:isError]
      assert_includes wrong.dig(:content, 0, :text), "This id is a KitSection. Use kit_section_show."
      refute_equal "Resource was not found in this API scope", wrong.dig(:content, 0, :text)
      assert_equal mcp_tool_error_text("Resource was not found in this API scope"), outside.dig(:content, 0, :text)
      refute_includes outside.dig(:content, 0, :text), "HiddenNote"
      refute_includes outside.dig(:content, 0, :text), "kit_section_show"
    end
  end

  def test_describe_and_instructions_point_at_describe_not_a_docs_tool
    with_press_kit_surface do
      described = call_tool("describe", type: "PressKit")
      listed = listed_tool("describe")
      create = listed_tool("create")
      instructions = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 1,
          "method" => "initialize",
          "params" => { "protocolVersion" => "2025-06-18", "capabilities" => {}, "clientInfo" => { "name" => "test" } }
        },
        access_grant: @grant
      ).body.dig(:result, :instructions)

      refute described[:isError]
      refute_includes listed[:description], "docs tool"
      refute_includes listed[:description], "Call the docs"
      assert_includes create[:description], "Call describe"
      refute_includes create[:description], "Call the docs"
      assert_includes instructions,
                      "Call describe for the type paragraph, included tools, skills via read_skill, relationships, " \
                      "allowed parents, writable fields, and available actions"
      refute_includes instructions, "Call the docs"
      refute_includes instructions, "AccessGrant"
    end
  end

  private

  def with_press_kit_surface(custom_create: true, named_operations: false)
    with_isolated_api_configuration do
      recording = FakeRecording.new("kit-1", PRESS_KIT)
      @grant = press_kit_grant(recording)
      RecordingStudio.stub(:root_allowed?, ->(type) { type.to_s != PRESS_KIT }) do
        RecordingStudio.stub(:allowed_parent_types_for, lambda { |type|
          type.to_s == PRESS_KIT ? %w[McpTestKits::Center] : []
        }) do
          register_press_kit(custom_create: custom_create, named_operations: named_operations)
          yield
        end
      end
    end
  end

  def register_press_kit(custom_create: true, named_operations: false)
    RecordingStudioApi.register_capability_action(
      :create_section,
      capability: :accessible,
      input_contract: {
        fields: {
          type: { type: :string, required: true, allow_blank: false },
          content_type: { type: :string, required: false }
        }
      },
      handler: lambda { |context|
        params = context.params.to_h.with_indifferent_access
        {
          json: {
            section_type: params[:type],
            content_type: params[:content_type]
          }
        }
      }
    )
    register_tree_type(
      PRESS_KIT,
      operations: %i[index show create],
      capability_actions: %i[create_section],
      writable_attributes: %i[title],
      public_name: "PressKit"
    )
    if custom_create
      RecordingStudioApi.register_resource_handler(
        PRESS_KIT,
        :create,
        handler: ->(_context) { { json: { id: "kit-1", type: "PressKit" } } }
      )
    else
      RecordingStudioApi.register_default_resource_actions!(api: :public)
    end
    create_section = RecordingStudioMcp.tool_name(PRESS_KIT, :create_section)
    RecordingStudioMcp.register_tool(
      name: create_section,
      type: PRESS_KIT,
      action: :create_section,
      title: "Create section",
      description: "Create a section. Send type for the section type.",
      input: {
        "type" => { description: "Section type." }
      },
      output: "the section"
    )
    extras = [create_section]
    extras.concat(register_named_press_kit_operations) if named_operations
    ensure_tree_server(:public, extra_tools: extras)
  end

  def register_named_press_kit_operations
    RecordingStudioApi.register_resource_handler(
      PRESS_KIT,
      :show,
      handler: lambda { |context|
        { json: { id: context.recording.id, type: PRESS_KIT, title: "Kit" } }
      }
    )
    create_press_kit = RecordingStudioMcp.tool_name(PRESS_KIT, :create)
    show_press_kit = RecordingStudioMcp.tool_name(PRESS_KIT, :show)
    RecordingStudioMcp.register_tool(
      name: create_press_kit,
      type: PRESS_KIT,
      operation: :create,
      title: "Create press kit",
      description: "Create a press kit.",
      input: {},
      output: "the kit"
    )
    RecordingStudioMcp.register_tool(
      name: show_press_kit,
      type: PRESS_KIT,
      operation: :show,
      title: "Show press kit",
      description: "Show a press kit.",
      input: {},
      output: "the kit"
    )
    [create_press_kit, show_press_kit]
  end

  def press_kit_grant(recording)
    relation = FakeRelation.new(recording)
    grant = Struct.new(:api_client, :credential, :access_recording, :root_recording, :role).new(
      nil, nil, nil, nil, :admin
    )
    grant.define_singleton_method(:accessible_recordings) { |**| relation }
    grant.define_singleton_method(:authorized?) { |**| true }
    grant.define_singleton_method(:authorize!) { |**| true }
    grant
  end

  def listed_tool(name)
    result = RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
      access_grant: @grant
    )
    result.body.dig(:result, :tools).find { |tool| tool[:name] == name }
  end

  def call_tool(name, **arguments)
    RecordingStudioMcp::Protocol.handle(
      {
        "jsonrpc" => "2.0",
        "id" => 3,
        "method" => "tools/call",
        "params" => { "name" => name, "arguments" => arguments }
      },
      access_grant: @grant
    ).body.fetch(:result)
  end
end
