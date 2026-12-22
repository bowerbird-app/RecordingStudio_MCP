# frozen_string_literal: true

require "recording_studio"
require "recording_studio_api"
require "recording_studio_oauth"

module RecordingStudioMcp
  class Engine < ::Rails::Engine
    isolate_namespace RecordingStudioMcp

    initializer "recording_studio_mcp.load_config" do |app|
      if app.respond_to?(:config_for)
        begin
          yaml = begin
            app.config_for(:recording_studio_mcp)
          rescue StandardError
            nil
          end
          RecordingStudioMcp.configuration.merge!(yaml) if yaml.respond_to?(:each)
        rescue StandardError
          nil
        end
      end

      if app.config.respond_to?(:x) && app.config.x.respond_to?(:recording_studio_mcp)
        xcfg = app.config.x.recording_studio_mcp
        if xcfg.respond_to?(:to_h)
          RecordingStudioMcp.configuration.merge!(xcfg.to_h)
        elsif xcfg.respond_to?(:each_pair)
          hash = {}
          xcfg.each_pair { |key, value| hash[key] = value }
          RecordingStudioMcp.configuration.merge!(hash) if hash.any?
        end
      end
    end

    initializer "recording_studio_mcp.grant_snapshot" do
      config.to_prepare { RecordingStudioMcp::GrantPrimeSnapshot.install! }
    end

    initializer "recording_studio_mcp.admin" do
      config.to_prepare do
        RecordingStudioMcp::Admin.register!
      end
    end

    initializer "recording_studio_mcp.logs" do
      config.to_prepare { RecordingStudioMcp::LogsRegistration.register! }
    end

    initializer "recording_studio_mcp.metrics" do
      config.to_prepare { RecordingStudioMcp::Metrics.register! }
    end

    initializer "recording_studio_mcp.operations" do
      config.to_prepare { RecordingStudioMcp::Api::Operations.register! }
    end

    rake_tasks do
      load File.expand_path("tasks/audit.rake", __dir__)
    end

    # Oauth 0.2+ registers public MCP via config.mcp_mount_path. Keep that path
    # aligned with this gem so public authorize accepts the MCP resource identity.
    # Named-API MCP identities live at `{mcp_mount_path}/apis/{api_key}`.
    config.after_initialize do
      RecordingStudioMcp.configuration.validate!
      RecordingStudioMcp::Events.install_inbox!
      RecordingStudioMcp::InboxObserver.install!
      RecordingStudioMcp::ChangeObserver.install!
      RecordingStudioMcp::PostgresBus.start!
      RecordingStudioMcp::AuthorizedBy.install!
      next unless defined?(RecordingStudioOauth)

      oauth = RecordingStudioOauth.configuration
      next unless oauth.respond_to?(:mcp_mount_path=)

      oauth.mcp_mount_path = ProtectedResourceMetadata.mcp_mount_path
    end
  end
end
