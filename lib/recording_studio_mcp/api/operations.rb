# frozen_string_literal: true

require "recording_studio_mcp/api/access"
require "recording_studio_mcp/api/operations/error_summary"
require "recording_studio_mcp/api/operations/failed_calls"
require "recording_studio_mcp/api/operations/failing_subscriptions"
require "recording_studio_mcp/api/operations/endpoints"

module RecordingStudioMcp
  module Api
    module Operations
      DEFAULT_HOURS = 24
      MAX_HOURS = 168
      DEFAULT_LIMIT = 20
      MAX_LIMIT = 100

      module_function

      def register!
        return unless defined?(RecordingStudioApi) && RecordingStudioApi.respond_to?(:register_endpoint)
        return unless operations_api?

        endpoints.each { |endpoint| register_endpoint!(endpoint) }
        tools.each { |tool| register_tool!(tool) }
      end

      def operations_api?
        Array(RecordingStudioApi.configuration.api_names).map(&:to_s).include?("operations")
      end

      def endpoints
        ENDPOINTS
      end

      def tools
        McpCopy::ENDPOINTS
      end

      def register_endpoint!(endpoint)
        return if RecordingStudioApi.registered_endpoint(endpoint.fetch(:name), api: :operations)

        RecordingStudioApi.register_endpoint(endpoint.fetch(:name), **endpoint_options(endpoint))
      end

      def endpoint_options(endpoint)
        copy = copy_for(endpoint.fetch(:name))
        {
          api: :operations,
          http_verb: :get,
          path: endpoint.fetch(:path),
          required_role: :view,
          input_contract: { fields: endpoint.fetch(:fields) },
          openapi: { summary: copy.fetch(:title), description: copy.fetch(:description) },
          handler: endpoint.fetch(:handler)
        }
      end

      def register_tool!(tool)
        return if RecordingStudioMcp.configuration.tool(tool.fetch(:name))

        RecordingStudioMcp.register_tool(
          name: tool.fetch(:name),
          endpoint: tool.fetch(:name).to_sym,
          title: tool.fetch(:title),
          description: tool.fetch(:description),
          input: {},
          output: tool.fetch(:output)
        )
      end

      def copy_for(name)
        McpCopy.for_name(name.to_s)
      end

      def authorize!(context)
        return if Access.can_view?(context)

        raise RecordingStudioApi::AuthorizationError, "You need view access to do this."
      end

      def hours_window(hours)
        value = hours.present? ? hours.to_i : DEFAULT_HOURS
        value = DEFAULT_HOURS if value <= 0
        [value, MAX_HOURS].min
      end

      def bounded_limit(limit)
        value = limit.present? ? limit.to_i : DEFAULT_LIMIT
        value = DEFAULT_LIMIT if value <= 0
        [value, MAX_LIMIT].min
      end

      def parse_since(since, hours: DEFAULT_HOURS)
        return hours_window(hours).hours.ago if since.blank?

        Time.zone.parse(since.to_s) || hours_window(hours).hours.ago
      rescue ArgumentError, TypeError
        hours_window(hours).hours.ago
      end

      def failed_logs
        return UsageLog.none unless UsageLog.table_available?

        UsageLog.where(failed: true)
      end

      def param(params, name)
        params[name] || params[name.to_s]
      end
    end
  end
end
