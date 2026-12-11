# frozen_string_literal: true

require "test_helper"
require "fileutils"
require "tmpdir"
require "generators/recording_studio_mcp/install/install_generator"

class InstallGeneratorTest < Minitest::Test
  INSTALL_TEMPLATE_PATH = File.expand_path(
    "../lib/generators/recording_studio_mcp/install/templates/INSTALL.md",
    __dir__
  )

  def with_temp_app(&)
    Dir.mktmpdir(&)
  end

  def build_generator(destination_root, options = {})
    RecordingStudioMcp::Generators::InstallGenerator.new(
      [],
      options,
      destination_root: destination_root
    )
  end

  def test_mount_engine_uses_configured_mount_path
    generator = build_generator("/tmp", mount_path: "/addons/mcp")
    routes = []

    generator.stub(:route, ->(value) { routes << value }) do
      generator.mount_engine
    end

    assert_equal ['mount RecordingStudioMcp::Engine, at: "/addons/mcp"'], routes
  end

  def test_default_mount_path_is_recording_studio_mcp
    generator = build_generator("/tmp")
    routes = []

    generator.stub(:route, ->(value) { routes << value }) do
      generator.mount_engine
    end

    assert_equal ['mount RecordingStudioMcp::Engine, at: "/recording_studio_mcp"'], routes
  end

  def test_show_readme_displays_install_guide_for_invoke_behavior
    generator = build_generator("/tmp")
    shown_templates = []

    generator.stub(:behavior, :invoke) do
      generator.stub(:readme, ->(template) { shown_templates << template }) do
        generator.show_readme
      end
    end

    assert_equal ["INSTALL.md"], shown_templates
  end

  def test_install_guide_points_at_mcp_and_api_metadata
    install_guide = File.read(INSTALL_TEMPLATE_PATH)

    assert_includes install_guide, "Oauth"
    assert_includes install_guide, "oauth-protected-resource/recording_studio_mcp"
    assert_includes install_guide, "recording_studio_mcp/oauth_discoveries#protected_resource"
    assert_includes install_guide, "draw_named_api_well_known"
    assert_includes install_guide, "events_enabled"
    assert_includes install_guide, "recording_studio_mcp_docs_for"
    refute_includes install_guide, "RecordingStudio v3"
    refute_includes install_guide, "FlatPack"
  end

  def test_initializer_template_does_not_enable_logs_summaries
    initializer = File.read(
      File.expand_path(
        "../lib/generators/recording_studio_mcp/install/templates/recording_studio_mcp_initializer.rb",
        __dir__
      )
    )

    refute_includes initializer, "logs_summaries_enabled"
    refute_includes initializer, "backfill_summaries"
    assert_includes initializer, "config.usage_log_retention = 30.days"
    assert_includes initializer, "config.event_coalesce_window = 2.seconds"
    assert_includes initializer, "config.event_deliveries_per_subscription = 12"
    assert_includes initializer, "config.event_delivery_period = 1.minute"
    assert_includes initializer, "describe_payload"
    assert_includes initializer, "type:, registration:, access_grant:"
    assert_includes initializer, "list_parent_id_types"
    refute_includes initializer, "ResourceIo::Index"
    refute_includes initializer, "RecordingStudioPresskits"
    refute_includes initializer, "RecordingStudioSupport"
  end

  def test_generator_does_not_add_flatpack_tailwind
    source = File.read(File.expand_path("../lib/generators/recording_studio_mcp/install/install_generator.rb", __dir__))

    refute_includes source, "add_tailwind_source"
    refute_includes source, "flatpack"
  end
end
