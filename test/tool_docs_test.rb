# frozen_string_literal: true

require "test_helper"

class ToolDocsTest < Minitest::Test
  include IsolatedApiConfiguration

  def test_describe_output_schema_includes_action_title_and_summary
    with_isolated_api_configuration do
      register_ping_capability
      register_tree_type("Page", capability_actions: %i[ping])
      schema = RecordingStudioMcp::ToolDocs.describe_output_schema(RecordingStudioMcp::Catalog.new(api: :public))
      properties = schema.fetch(:properties)

      assert_equal "string", properties.dig(:description, :type)
      assert_equal "array", properties.dig(:tools, :type)
      assert_equal "string", properties.dig(:tools, :items, :type)
      assert_equal "array", properties.dig(:skills, :type)
      assert_equal "array", properties.dig(:relationships, :type)
      assert_equal "string", properties.dig(:nesting, :type)
      assert properties.key?(:capability_actions)
      assert properties.key?(:writable_fields)
      assert properties.key?(:parent)
      assert_equal %w[object null], properties.dig(:parent, :type)
    end
  end

  def test_type_tags_use_registered_endpoint_tags_not_the_scalar_group
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      register_tree_type("Credit", openapi: { tag: { group: "Press kits" } })
      register_tree_type("Folder")
      RecordingStudioApi.register_endpoint(
        :list_published_press_kits,
        http_verb: :get,
        path: "published_press_kits",
        openapi: { tag: { group: "Press kits" }, tags: ["Press Kit"] },
        handler: ->(_context) { { records: [] } }
      )

      docs = RecordingStudioMcp::ToolDocs

      assert_equal ["Press Kit"], docs.type_tags("Credit", api: :public)
      assert_equal [], docs.type_tags("Folder", api: :public)
    end
  end

  def test_action_tags_inherit_the_gem_namespace_type_group
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      register_tree_type("RecordingStudioPresskits::PressKit", openapi: { tags: ["Press Kit"] })
      register_tree_type("RecordingStudioPresskits::Files")
      register_tree_type("Folder")
      docs = RecordingStudioMcp::ToolDocs
      names = ["RecordingStudioPresskits::PressKit", "RecordingStudioPresskits::Files", "Folder"]

      assert_equal ["Press Kit"], docs.action_tags(
        "RecordingStudioPresskits::Files", api: :public, type_names: names
      )
      assert_equal [], docs.type_tags("RecordingStudioPresskits::Files", api: :public)
      assert_equal ["Folder"], docs.action_tags("Folder", api: :public, type_names: names)
    end
  end

  def test_type_tags_use_the_type_registration_tags_when_present
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      register_tree_type("PressCenter", openapi: { tags: ["Press Center"] })

      assert_equal ["Press Center"], RecordingStudioMcp::ToolDocs.type_tags("PressCenter", api: :public)
    end
  end

  def test_metric_group_tags_keep_common_acronyms_uppercase
    docs = RecordingStudioMcp::ToolDocs

    assert_equal "AI Runs", docs.humanize_metric_group("ai_runs")
    assert_equal "API Keys", docs.humanize_metric_group("api_keys")
    assert_equal "MCP Calls", docs.humanize_metric_group("mcp_calls")
    assert_equal ["AI Runs"], docs.metric_tags("ai_runs-total")
    assert_equal ["API Keys"], docs.metric_tags("api_keys-created_over_time")
    assert_equal ["MCP Calls"], docs.metric_tags("mcp_calls-over_time")
    assert_equal ["Folders"], docs.metric_tags("folders-total")
  end

  def test_endpoint_output_schema_skips_4xx_only
    schema = RecordingStudioMcp::ToolDocs.endpoint_output_schema(
      endpoint_with_responses("400" => json_object_schema(error: { type: "string" }))
    )

    assert_nil schema
  end

  def test_endpoint_output_schema_skips_default_only
    schema = RecordingStudioMcp::ToolDocs.endpoint_output_schema(
      endpoint_with_responses("default" => json_object_schema(error: { type: "string" }))
    )

    assert_nil schema
  end

  def test_endpoint_output_schema_skips_array_root
    schema = RecordingStudioMcp::ToolDocs.endpoint_output_schema(
      endpoint_with_responses(
        "200" => json_content({ type: "array", items: { type: "object" } })
      )
    )

    assert_nil schema
  end

  def test_endpoint_output_schema_skips_ref_only
    schema = RecordingStudioMcp::ToolDocs.endpoint_output_schema(
      endpoint_with_responses("200" => json_content({ "$ref" => "#/components/schemas/Chat" }))
    )

    assert_nil schema
  end

  def test_typeless_named_tool_uses_explicit_openapi_tags
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.configuration.api :operations
      %i[public operations].each do |api|
        register_typeless_named_action(:accept_terms, api: api, openapi: { tags: ["Terms"] })
        tools = docs_tools(api)

        assert_equal ["Terms"], tools.fetch("accept_terms")["tags"], api.to_s
        assert_equal ["Overview"], tools.fetch("list")["tags"], api.to_s
      end
    end
  end

  def test_typeless_named_tool_uses_tag_group_like_endpoint_tags
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.register_endpoint(
        :list_terms,
        http_verb: :get,
        path: "terms",
        openapi: { tag: { group: "Terms" }, tags: ["Terms"] },
        handler: ->(_context) { { records: [] } }
      )
      register_ping_capability
      register_typeless_named_action(
        :accept_terms,
        openapi: { tag: { group: "Terms" } },
        capability_actions: %i[accept_terms ping]
      )
      ping_page = RecordingStudioMcp.tool_name("Page", :ping)
      RecordingStudioMcp.register_tool(
        name: ping_page,
        type: "Page",
        action: :ping,
        title: "Ping page",
        description: "Ping a page.",
        input: {},
        output: "ok"
      )
      ensure_tree_server(:public, extra_tools: %w[accept_terms] + [ping_page])
      tools = docs_tools(:public)

      assert_equal ["Terms"], tools.fetch("accept_terms")["tags"]
      assert_equal ["Page"], tools.fetch(ping_page)["tags"]
      assert_equal ["Overview"], tools.fetch("list")["tags"]
    end
  end

  def test_typeless_named_tool_uses_openapi_for_tags_not_the_owner_type
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      RecordingStudioApi.register_capability_action(
        :accept_terms,
        capability: :accessible,
        handler: ->(_context) { { json: { ok: true } } },
        openapi: { summary: "Accept terms" },
        openapi_for: lambda { |type:, action:|
          next {} unless type.to_s == "Workspace" && action.present?

          { tags: ["Terms"], tag: { group: "Terms" } }
        }
      )
      register_tree_type("Workspace", capability_actions: %i[accept_terms])
      RecordingStudioMcp.register_tool(
        name: "accept_terms",
        action: :accept_terms,
        title: "Accept terms",
        description: "Accept the current terms.",
        input: {},
        output: "ok"
      )
      ensure_tree_server(:public, extra_tools: %w[accept_terms])
      spec = RecordingStudioMcp::Documentation.openapi(api: :public)
      tools = spec.dig("x-mcp", "tools").index_by { |tool| tool["name"] }
      tag_names = spec.fetch("tags").map { |tag| tag["name"] }

      assert_equal ["Terms"], tools.fetch("accept_terms")["tags"]
      assert_includes tag_names, "Terms"
      refute_equal ["Overview"], tools.fetch("accept_terms")["tags"]
      refute_equal ["Workspace"], tools.fetch("accept_terms")["tags"]
      refute_includes tools.fetch("accept_terms")["tags"], "Workspace"
      assert_equal ["Overview"], tools.fetch("list")["tags"]
    end
  end

  def test_typeless_named_tool_without_tags_stays_in_overview
    with_isolated_api_configuration do
      RecordingStudioApi.configuration.api :public
      register_typeless_named_action(:accept_terms, openapi: {})
      tools = docs_tools(:public)

      assert_equal ["Overview"], tools.fetch("accept_terms")["tags"]
      assert_equal ["Overview"], tools.fetch("list")["tags"]
    end
  end

  def test_endpoint_output_schema_prefers_200_among_multiple_2xx
    schema = RecordingStudioMcp::ToolDocs.endpoint_output_schema(
      endpoint_with_responses(
        "201" => json_object_schema(created: { type: "boolean" }),
        "200" => json_object_schema(chats: { type: "array" })
      )
    )

    assert_equal "array", schema.dig(:properties, :chats, :type)
    refute schema.dig(:properties, :created)
  end

  def register_typeless_named_action(name, openapi:, api: :public, capability_actions: nil)
    RecordingStudioApi.register_capability_action(
      name,
      capability: :accessible,
      api: api,
      handler: ->(_context) { { json: { ok: true } } },
      openapi: openapi
    )
    allow_sensitive = api.to_s == "operations"
    register_tree_type(
      "Page",
      api: api,
      capability_actions: capability_actions || [name],
      allow_sensitive: allow_sensitive
    )
    unless RecordingStudioMcp.configuration.tool(name.to_s)
      RecordingStudioMcp.register_tool(
        name: name.to_s,
        action: name,
        title: name.to_s.tr("_", " ").capitalize,
        description: "Typeless named action.",
        input: {},
        output: "ok"
      )
    end
    ensure_tree_server(api, extra_tools: [name.to_s], allow_sensitive: allow_sensitive)
  end

  def docs_tools(api)
    RecordingStudioMcp::Documentation.openapi(api: api).dig("x-mcp", "tools").index_by { |tool| tool["name"] }
  end

  def json_object_schema(**properties)
    json_content({ type: "object", properties: properties })
  end

  def json_content(schema)
    {
      content: {
        "application/json" => {
          schema: schema
        }
      }
    }
  end

  def endpoint_with_responses(responses)
    RecordingStudioApi::RegisteredEndpoint.new(
      name: :demo,
      http_verb: :get,
      path: "demo",
      handler: ->(_context) { {} },
      openapi: { responses: responses }
    )
  end
end
