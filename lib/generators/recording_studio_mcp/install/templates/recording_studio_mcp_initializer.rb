# frozen_string_literal: true

RecordingStudioMcp.configure do |config|
  config.mcp_mount_path = "/recording_studio_mcp"
  config.oauth_protected_resource_path = "/.well-known/oauth-protected-resource/recording_studio_mcp"
  config.oauth_engine_mount_path = "/recording_studio_oauth"
  # Native clients may omit Origin. Browser clients must match the MCP host or an entry here.
  # config.allowed_origins = ["https://assistant.example"]
  # Optional String or ->(access_grant:) { ... } under Guides.
  # The docs page has no grant, so the callable receives nil there. Return nil to omit it.
  # config.instructions_suffix = "Prefer list then show before you write."
  # Optional. Callable that receives the default describe hash and may return a replacement.
  # Signature: ->(payload, type:, registration:, access_grant:) { payload }
  # config.describe_payload = lambda { |payload, type:, registration:, access_grant:|
  #   type == "PressKit" ? payload.merge("hint" => "List sections with parent_id") : payload
  # }
  # Optional. Index types whose list tool advertises parent_id. Intersected with
  # types that allow index. Hosts that run Presskits or Support set this.
  # config.list_parent_id_types = %w[Page]
  # resources/list page size. Recordings are ordered by id. Default is 100.
  # config.resources_page_size = 100
  # How long to keep raw MCP usage logs. Must be a positive duration. Default is 30 days.
  # config.usage_log_retention = 30.days
  # ChatGPT MCP Events (webhook delivery). Off by default. Generate migrations, migrate, then enable.
  # config.events_enabled = true
  # config.event_subscription_ttl = 24.hours
  # config.event_subscriptions_per_principal = 50
  # config.event_callback_host_allowed = ->(host) { host.end_with?(".example") }
  # config.event_coalesce_window = 2.seconds
  # config.event_deliveries_per_subscription = 12
  # config.event_delivery_period = 1.minute
  # Live MCP docs. The gem adds no gate of its own. Set documentation_access to
  # :authenticated, :public, or a callable the host owns (featured_in uses Admin-root Accessible).
  # config.documentation_enabled = true
  # config.documentation_access = :authenticated
  # config.documentation_layout_name = "recording_studio/default_layout"
end

# Optional. MCP UI is not a dependency of this gem. Pass ui: on the API
# operation and register the widget in MCP UI. Nothing else to wire.

# Host-owned. This gem registers MCP usage metrics; expose them once:
# RecordingStudioMetrics::Api.register!(api: :operations)

# Optional. Register events that may notify subscribed MCP clients.
# `inbox changed` is registered by this gem at boot. When Notifications is
# installed, MCP listens on Core after_service for newly stored inbox rows.
# RecordingStudioMcp.register_event("recording updated")
# RecordingStudioMcp.register_event("recording updated") do |event|
#   event.on :recording_updated
#   event.types "Page", "Document"
#   event.if { |recording| recording.published? }
# end
# RecordingStudioMcp.register_event("comment added")
# RecordingStudioMcp.notify("comment added", recording: comment.recording)

# Tools are opt-in. Register copy, then include names on a server. describe is always on.
# RecordingStudioMcp.register_type(type: "Page", description: "A page under a folder or workspace.")
# RecordingStudioMcp.register_tool(
#   name: "ping",
#   endpoint: :ping,
#   title: "Ping",
#   description: "Confirm this named API can reach a registered endpoint.",
#   input: {},
#   output: "ok"
# )
# RecordingStudioMcp.register_server(:public, api: :public) do
#   include_tools :list, :show, :create, :update, :ping
# end
