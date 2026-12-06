# frozen_string_literal: true

require "test_helper"

class CatalogMetricToolsTest < Minitest::Test
  include RecordableMetricToolHelpers

  def test_discovery_lists_one_tool_per_exposed_metric
    with_widget_metrics do
      surface = RecordingStudioMcp::ToolSurface.for(api: "public")
      total = tool(surface, "widgets-total")
      series = tool(surface, "widgets-created_over_time")

      assert_equal %w[describe read_skill widgets-created_over_time widgets-total], surface.tool_names
      assert_equal true, surface.catalog_metric_tools?
      assert_equal false, surface.recordable_metric_tools?
      assert_equal true, surface.read_only_tool?("widgets-total")
      assert_equal "Widgets", total.fetch(:title)
      assert_equal "How many widgets.", total.fetch(:description)
      assert_equal false, total.dig(:inputSchema, :additionalProperties)
      assert_equal false, total.dig(:inputSchema, :properties, :filters, :additionalProperties)
      assert_equal %w[closed open], total.dig(:inputSchema, :properties, :filters, :properties, :status, :enum).sort
      refute total.dig(:inputSchema, :properties).key?(:from)
      start_window = RecordingStudioMcp::MetricTools::ArgumentPlan::START_WINDOW
      end_window = RecordingStudioMcp::MetricTools::ArgumentPlan::END_WINDOW
      assert_equal start_window, series.dig(:inputSchema, :properties, :start, :description)
      assert_equal start_window, series.dig(:inputSchema, :properties, :start_at, :description)
      assert_equal end_window, series.dig(:inputSchema, :properties, :end, :description)
      assert_equal end_window, series.dig(:inputSchema, :properties, :end_at, :description)
      assert_equal %w[day week], series.dig(:inputSchema, :properties, :interval, :enum)
      assert_equal ["status"], series.dig(:inputSchema, :properties, :group_by, :enum)
      assert_equal false, series.dig(:inputSchema, :additionalProperties)
      assert_includes RecordingStudioMcp::Instructions.text, "same as from"
      refute_includes RecordingStudioMcp::Instructions.text, "filter object of attribute names"
    end
  end

  def test_execute_returns_the_handler_error_for_a_bad_window_and_unknown_argument
    with_widget_metrics do
      grant = catalog_grant(allowed: true)
      unknown = RecordingStudioMcp::Dispatcher.call(
        tool_name: "widgets-created_over_time",
        arguments: { "nope" => "1" },
        access_grant: grant
      )
      window = RecordingStudioMcp::Dispatcher.call(
        tool_name: "widgets-created_over_time",
        arguments: { "from" => "2026-04-01T00:00:00Z", "start" => "2026-04-02T00:00:00Z" },
        access_grant: grant
      )

      assert_equal true, unknown[:isError]
      assert_equal mcp_tool_error_text("Unknown argument nope"),
                   unknown.dig(:content, 0, :text)
      assert_equal true, window[:isError]
      assert_equal mcp_tool_error_text("start and from must match when both are provided"),
                   window.dig(:content, 0, :text)
    end
  end

  def test_listed_metric_authorization_error_is_a_tool_error
    authorize = lambda do |context|
      params = context.params
      metric_name = params[:name] || params["name"]
      raise RecordingStudioApi::AuthorizationError, "Not authorized to run this metric" if metric_name.present?

      true
    end
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_widgets(authorize)
        include_metric_server(tree: false)
        grant = catalog_grant(allowed: true)
        assert_includes RecordingStudioMcp::ToolSurface.for(access_grant: grant).tool_names, "widgets-total"

        result = RecordingStudioMcp::Protocol.handle(
          {
            "jsonrpc" => "2.0",
            "id" => 8,
            "method" => "tools/call",
            "params" => { "name" => "widgets-total", "arguments" => {} }
          },
          access_grant: grant
        )

        assert_nil result.body[:error]
        assert_equal true, result.body.dig(:result, :isError)
        assert_equal mcp_tool_error_text("Not authorized to run this metric"),
                     result.body.dig(:result, :content, 0, :text)
      end
    end
  end

  def test_string_filters_are_a_tool_error
    with_widget_metrics do
      result = RecordingStudioMcp::Dispatcher.call(
        tool_name: "widgets-total",
        arguments: { "filters" => "open" },
        access_grant: catalog_grant(allowed: true)
      )

      assert_equal true, result[:isError]
      assert_equal mcp_tool_error_text("filters must be an object"), result.dig(:content, 0, :text)
    end
  end

  def test_non_object_arguments_are_invalid_params
    with_widget_metrics do
      result = RecordingStudioMcp::Protocol.handle(
        {
          "jsonrpc" => "2.0",
          "id" => 7,
          "method" => "tools/call",
          "params" => { "name" => "widgets-total", "arguments" => [1] }
        },
        access_grant: catalog_grant(allowed: true)
      )

      assert_equal RecordingStudioMcp::Protocol::INVALID_PARAMS, result.body.dig(:error, :code)
    end
  end

  def test_authorize_hook_hides_the_tool_and_execute_is_denied
    with_widget_metrics do
      hidden = RecordingStudioMcp::ToolSurface.for(access_grant: catalog_grant(allowed: false))
      shown = RecordingStudioMcp::ToolSurface.for(access_grant: catalog_grant(allowed: true))
      denied = RecordingStudioMcp::Dispatcher.call(
        tool_name: "widgets-total",
        arguments: {},
        access_grant: catalog_grant(allowed: false)
      )
      tool = RecordingStudioMcp::MetricTools.collect_catalog(
        RecordingStudioMcp::Catalog.new(api: "public"),
        nil
      ).find { |candidate| candidate.name.to_s == "widgets-total" }
      error = assert_raises(RecordingStudioApi::AuthorizationError) do
        RecordingStudioMcp::MetricTools.execute(tool, {}, catalog_grant(allowed: false))
      end

      refute_includes hidden.tool_names, "widgets-total"
      assert_includes shown.tool_names, "widgets-total"
      assert_equal true, denied[:isError]
      assert_includes denied.dig(:content, 0, :text), "Unknown tool widgets-total"
      assert_equal "Not authorized to run this metric", error.message
    end
  end

  def test_catalog_tools_skip_the_recordable_view_gate
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_folder_and_page_metrics
        register_widgets(->(_context) { true })
        include_metric_server(tree: true)
        surface = RecordingStudioMcp::ToolSurface.for(access_grant: catalog_grant(allowed: false))

        refute_includes surface.tool_names, "folders-total"
        assert_includes surface.tool_names, "widgets-total"
      end
    end
  end

  def test_tools_list_uses_include_tool_copy_or_metric_defaults
    with_widget_metrics do
      defaults = tools_list(catalog_grant(allowed: true)).find { |entry| entry[:name] == "widgets-total" }

      RecordingStudioMcp.register_server(:public, api: :public) do
        include_tool "widgets-total", title: "Host widgets", description: "Host widget count."
      end
      overridden = tools_list(catalog_grant(allowed: true)).find { |entry| entry[:name] == "widgets-total" }

      assert_equal "Widgets", defaults.fetch(:title)
      assert_equal "How many widgets.", defaults.fetch(:description)
      assert_equal "Host widgets", overridden.fetch(:title)
      assert_equal "Host widget count.", overridden.fetch(:description)
    end
  end

  def test_included_catalog_metric_outside_allowlist_fails_boot
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_widgets(->(_context) { true })
        RecordingStudioMcp.configuration.catalog_metric_resources = ["other"]
        RecordingStudioMcp.register_server(:public, api: :public) { include_tool "widgets-total" }

        error = assert_raises(RecordingStudioApi::ConfigurationError) do
          RecordingStudioMcp.configuration.catalogs.build!
        end

        assert_equal(
          "MCP server public includes catalog metric widgets-total that catalog_metric_resources excludes",
          error.message
        )
      end
    end
  end

  def test_resource_allowlist_limits_catalog_tools
    with_widget_metrics do
      RecordingStudioMcp.configuration.catalog_metric_resources = ["other"]
      include_metric_server(tree: false)
      hidden = RecordingStudioMcp::ToolSurface.for(api: "public").tool_names

      RecordingStudioMcp.configuration.catalog_metric_resources = ["widgets"]
      include_metric_server(tree: false)
      shown = RecordingStudioMcp::ToolSurface.for(api: "public").tool_names

      RecordingStudioMcp.configuration.catalog_metric_resources = []
      include_metric_server(tree: false)
      empty = RecordingStudioMcp::ToolSurface.for(api: "public").tool_names

      refute_includes hidden, "widgets-total"
      assert_includes shown, "widgets-total"
      refute_includes empty, "widgets-total"
    end
  end

  def test_bad_metric_name_is_skipped
    warnings = StringIO.new
    previous = Rails.logger
    Rails.logger = Logger.new(warnings)
    leaf = "a" * 60
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        RecordingStudioMetrics.register(:widgets, model: RecordableMetricToolHelpers::Folder, blast_radius: :root) do
          count :total, title: "Widgets", expose: { api: [:public] }
          count leaf.to_sym, title: "Long", expose: { api: [:public] }
        end
        include_metric_server(tree: false)
        names = RecordingStudioMcp::ToolSurface.for(api: "public").tool_names

        assert_includes names, "widgets-total"
        refute_includes names, "widgets-#{leaf}"
      end
    end
    assert_includes warnings.string, "WARN --"
    assert_includes warnings.string, "widgets.#{leaf}"
  ensure
    Rails.logger = previous if previous
  end

  def test_catalog_metric_name_collision_is_skipped
    warnings = StringIO.new
    previous = Rails.logger
    Rails.logger = Logger.new(warnings)
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_widgets(->(_context) { true })
        RecordingStudioApi.register_endpoint(
          "widgets-total",
          http_verb: :get,
          path: "widgets-total",
          handler: ->(_context) { { ok: true } }
        )
        include_metric_server(tree: false)
        include_api_endpoints
        surface = RecordingStudioMcp::ToolSurface.for(api: "public")

        assert_equal 1, surface.tool_names.count("widgets-total")
        assert_nil surface.metric_tool("widgets-total")
        assert_equal :get, surface.endpoint_for("widgets-total").http_verb
        assert_includes surface.tool_names, "widgets-created_over_time"
      end
    end
    assert_includes warnings.string, "WARN --"
    assert_includes warnings.string, "widgets-total"
  ensure
    Rails.logger = previous if previous
  end

  def test_surface_collects_the_catalog_once_for_several_metric_tools
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_widgets(->(_context) { true })
        register_gadgets
        include_metric_server(tree: false)
        RecordingStudioApi.register_endpoint(
          "ping",
          http_verb: :get,
          path: "ping",
          handler: ->(_context) { { ok: true } }
        )
        include_api_endpoints
        grant = catalog_grant(allowed: true)
        collects = 0
        granted = 0
        discoveries = 0
        original_collect = RecordingStudioMcp::MetricTools.method(:collect_catalog)
        original_discover = RecordingStudioMetrics::Api::DiscoveryHandler.method(:call)

        RecordingStudioMcp::MetricTools.stub(:collect_catalog, lambda { |*args, **kwargs|
          collects += 1
          granted += 1 if args[1]
          original_collect.call(*args, **kwargs)
        }) do
          RecordingStudioMetrics::Api::DiscoveryHandler.stub(:call, lambda { |*args, **kwargs|
            discoveries += 1
            original_discover.call(*args, **kwargs)
          }) do
            surface = RecordingStudioMcp::ToolSurface.for(access_grant: grant)

            assert_operator surface.tool_names.count { |name| name.start_with?("widgets-", "gadgets-") }, :>=, 4
            assert_includes surface.tool_names, "ping"
          end
        end

        assert_equal 1, granted
        assert_operator collects, :<=, 2
        assert_equal 2, discoveries
      end
    end
  end

  def test_tools_call_reuses_one_tool_surface_and_one_catalog
    with_widget_metrics do
      grant = catalog_grant(allowed: true)
      builds = 0
      granted = 0
      original_for = RecordingStudioMcp::ToolSurface.method(:for)
      original_collect = RecordingStudioMcp::MetricTools.method(:collect_catalog)

      RecordingStudioMcp::ToolSurface.stub(:for, lambda { |**kwargs|
        builds += 1
        original_for.call(**kwargs)
      }) do
        RecordingStudioMcp::MetricTools.stub(:collect_catalog, lambda { |*args, **kwargs|
          granted += 1 if args[1]
          original_collect.call(*args, **kwargs)
        }) do
          surface = RecordingStudioMcp::ToolSurface.for(access_grant: grant)
          context = RecordingStudioMcp::RequestContext.new(
            request_id: 1,
            protocol_version: RecordingStudioMcp::Configuration::MODERN_PROTOCOL_VERSION,
            access_grant: grant
          )
          context.attach_tool_surface(surface)
          result = RecordingStudioMcp::Protocol.handle(
            {
              "jsonrpc" => "2.0",
              "id" => 4,
              "method" => "tools/call",
              "params" => { "name" => "widgets-total", "arguments" => {} }
            },
            access_grant: grant,
            request_context: context
          )

          refute result.body[:error]
          refute_includes result.body.dig(:result, :content, 0, :text).to_s, "Unknown tool"
        end
      end

      assert_equal 1, builds
      assert_equal 1, granted
    end
  end

  private

  def with_widget_metrics
    with_isolated_api_configuration do
      with_recordable_metric_registry do
        register_widgets(->(context) { context.access_grant.allowed })
        include_metric_server(tree: false)
        yield
      end
    end
  end

  def register_gadgets
    RecordingStudioMetrics.register(
      :gadgets,
      model: RecordableMetricToolHelpers::Page,
      blast_radius: :site,
      api_authorize: ->(_context) { true }
    ) do
      count :total, title: "Gadgets", description: "How many gadgets.", expose: { api: [:public] }
      count :open, title: "Open gadgets", description: "Open gadgets.", expose: { api: [:public] }
    end
  end

  def register_widgets(authorize)
    RecordingStudioMetrics.register(
      :widgets,
      model: RecordableMetricToolHelpers::Folder,
      blast_radius: :site,
      api_authorize: authorize
    ) do
      count :total, title: "Widgets", description: "How many widgets.", expose: { api: [:public] } do
        filter :status, type: :enum, field: :status, options: %w[open closed], label: "Status"
      end
      timeseries :created_over_time,
                 title: "Widgets over time",
                 field: :created_at,
                 intervals: %i[day week],
                 group_by: %i[status],
                 expose: { api: [:public] }
    end
  end

  def catalog_grant(allowed:)
    client = Struct.new(:api_key).new("public")
    recording = Object.new
    Struct.new(
      :api_client, :credential, :access_recording, :root_recording, :scope_recording, :allowed,
      keyword_init: true
    ) do
      def authorized?(**)
        allowed
      end

      def actor
        nil
      end

      def accessible_recordings(**)
        []
      end
    end.new(
      api_client: client,
      credential: nil,
      access_recording: nil,
      root_recording: recording,
      scope_recording: recording,
      allowed: allowed
    )
  end

  def tool(surface, name)
    surface.tool_definitions.find { |entry| entry.fetch(:name) == name }
  end

  def tools_list(grant)
    RecordingStudioMcp::Protocol.handle(
      { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
      access_grant: grant
    ).body.dig(:result, :tools)
  end
end
