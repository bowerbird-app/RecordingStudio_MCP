# frozen_string_literal: true

require "test_helper"

class AdvertisedOutputSchemaTest < Minitest::Test
  include IsolatedApiConfiguration

  def test_bare_object_action_tool_uses_output_text_as_description
    with_isolated_api_configuration do
      register_ping_capability
      register_tree_type("Page", capability_actions: %i[ping])
      name = RecordingStudioMcp.tool_name("Page", :ping)
      RecordingStudioMcp.register_tool(
        name: name,
        type: "Page",
        action: :ping,
        title: "Ping page",
        description: "Ping a page.",
        input: {},
        output: "the image is set"
      )
      ensure_tree_server(:public, extra_tools: [name])

      schema = listed_schema(name)
      docs_schema = docs_schema(name)

      assert_equal "object", schema_type(schema)
      assert_equal "the image is set", schema_description(schema)
      refute schema.key?(:properties)
      refute schema.key?("properties")
      assert_equal "object", docs_schema.fetch("type")
      assert_equal "the image is set", docs_schema.fetch("description")
      refute docs_schema.key?("properties")
    end
  end

  def test_endpoint_without_responses_uses_output_text
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.register_endpoint(
        :workspace_set_image,
        http_verb: :post,
        path: "workspace_set_image",
        openapi: { summary: "Set a workspace image" },
        handler: ->(_context) { { ok: true } }
      )
      RecordingStudioMcp.register_tool(
        name: "workspace_set_image",
        endpoint: :workspace_set_image,
        title: "Set workspace image",
        description: "Set the workspace image.",
        input: {},
        output: "the image is set"
      )
      publish_mcp_server(:public, tools: %w[workspace_set_image])

      schema = listed_schema("workspace_set_image")
      docs_schema = docs_schema("workspace_set_image")

      assert_equal "object", schema_type(schema)
      assert_equal "the image is set", schema_description(schema)
      refute schema.key?(:properties)
      refute schema.key?("properties")
      assert_equal "the image is set", docs_schema.fetch("description")
      refute docs_schema.key?("properties")
    end
  end

  def test_declared_schema_with_properties_is_unchanged
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.register_endpoint(
        :list_agent_chats,
        http_verb: :get,
        path: "agent_chats",
        openapi: {
          summary: "List agent chats",
          responses: {
            "200" => {
              content: {
                "application/json" => {
                  schema: {
                    type: "object",
                    properties: { chats: { type: "array" } },
                    required: ["chats"]
                  }
                }
              }
            }
          }
        },
        handler: ->(_context) { { chats: [] } }
      )
      RecordingStudioMcp.register_tool(
        name: "list_agent_chats",
        endpoint: :list_agent_chats,
        title: "List agent chats",
        description: "List chats.",
        input: {},
        output: "the image is set"
      )
      publish_mcp_server(:public, tools: %w[list_agent_chats])

      schema = listed_schema("list_agent_chats")
      docs_schema = docs_schema("list_agent_chats")

      assert_equal "array", schema.dig(:properties, :chats, :type) || schema.dig("properties", "chats", "type")
      assert_equal ["chats"], schema[:required] || schema["required"]
      refute_equal "the image is set", schema_description(schema)
      assert_equal ["chats"], docs_schema.fetch("required")
      refute_equal "the image is set", docs_schema["description"]
    end
  end

  def test_no_output_and_no_schema_omits_output_for_an_endpoint
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.register_endpoint(
        :silent_ping,
        http_verb: :get,
        path: "silent_ping",
        openapi: { summary: "Silent ping" },
        handler: ->(_context) { { ok: true } }
      )
      RecordingStudioMcp.register_tool(
        name: "silent_ping",
        endpoint: :silent_ping,
        title: "Silent ping",
        description: "Ping with no result copy.",
        input: {}
      )
      publish_mcp_server(:public, tools: %w[silent_ping])

      listed = RecordingStudioMcp::Tools.definitions.find { |tool| tool[:name] == "silent_ping" }
      docs = docs_tools.fetch("silent_ping")

      refute listed.key?(:outputSchema)
      refute docs.key?("outputSchema")
    end
  end

  def test_bare_action_without_output_keeps_object_schema
    with_isolated_api_configuration do
      register_ping_capability
      register_tree_type("Page", capability_actions: %i[ping])
      name = RecordingStudioMcp.tool_name("Page", :ping)
      RecordingStudioMcp.register_tool(
        name: name,
        type: "Page",
        action: :ping,
        title: "Ping page",
        description: "Ping a page.",
        input: {}
      )
      ensure_tree_server(:public, extra_tools: [name])

      schema = listed_schema(name)

      assert_equal "object", schema_type(schema)
      assert schema_description(schema).blank?
      refute schema.key?(:properties)
      refute schema.key?("properties")
    end
  end

  def test_advertised_helper_does_not_invent_properties
    described = RecordingStudioMcp::ToolDocs::AdvertisedOutput.schema({ type: "object" }, "ok")
    rich = RecordingStudioMcp::ToolDocs::AdvertisedOutput.schema(
      { type: "object", properties: { chats: { type: "array" } } },
      "ok"
    )
    missing = RecordingStudioMcp::ToolDocs::AdvertisedOutput.schema(nil, nil)

    assert_equal({ type: "object", description: "ok" }, described)
    refute described.key?(:properties)
    assert_equal({ type: "object", properties: { chats: { type: "array" } } }, rich)
    assert_nil missing
  end

  private

  def listed_schema(name)
    RecordingStudioMcp::Tools.definitions.find { |tool| tool[:name] == name }.fetch(:outputSchema)
  end

  def docs_tools
    RecordingStudioMcp::Documentation.openapi(api: :public).dig("x-mcp", "tools").index_by { |tool| tool["name"] }
  end

  def docs_schema(name)
    docs_tools.fetch(name).fetch("outputSchema")
  end

  def schema_type(schema)
    schema[:type] || schema["type"]
  end

  def schema_description(schema)
    schema[:description] || schema["description"]
  end
end
