# frozen_string_literal: true

require "json"
require "test_helper"

class RecordingStudioMcpTest < Minitest::Test
  def test_version_is_0_54_12
    assert_equal "0.54.12", ::RecordingStudioMcp::VERSION
  end

  def test_engine_exists
    assert_kind_of Class, ::RecordingStudioMcp::Engine
  end

  def test_gemspec_pins_live_addons
    gemspec = File.read(File.expand_path("../recording_studio_mcp.gemspec", __dir__))

    assert_includes gemspec, 'spec.add_dependency "recording_studio", ">= 7.0", "< 8.0"'
    assert_includes gemspec, 'spec.add_dependency "recording_studio_admin", ">= 2.19.0", "< 3.0"'
    refute_includes gemspec, '"recording_studio_admin", ">= 2.0", "< 2.6"'
    assert_includes gemspec, 'spec.add_dependency "recording_studio_api", ">= 1.25.0", "< 2.0"'
    assert_includes gemspec, 'spec.add_dependency "recording_studio_logs", ">= 0.8.0", "< 1.0"'
    assert_includes gemspec, 'spec.add_dependency "recording_studio_metrics", ">= 0.9.0", "< 1.0"'
    refute_includes gemspec, "recording_studio_mcp_ui"
    assert_includes gemspec, 'spec.add_dependency "recording_studio_oauth", ">= 0.22.0", "< 1.0"'
    refute_includes gemspec, '"recording_studio_oauth", "~> 0.10"'
    refute_includes gemspec, "recording_studio_users"
    refute_includes gemspec, "doorkeeper"
    refute_includes gemspec, "omniauth"
    refute_includes gemspec, "recording_studio_site_settings"
    refute_includes gemspec, "flat_pack"
  end

  def test_gemspec_excludes_cursor_config
    spec = Gem::Specification.load(File.expand_path("../recording_studio_mcp.gemspec", __dir__))
    cursor_files = spec.files.select { |path| path == ".cursor" || path.split("/").include?(".cursor") }

    assert_empty cursor_files, "gemspec must not package .cursor/ (got #{cursor_files.inspect})"
  end

  def test_gemspec_excludes_docs_and_sourcey
    spec = Gem::Specification.load(File.expand_path("../recording_studio_mcp.gemspec", __dir__))
    gemspec = File.read(File.expand_path("../recording_studio_mcp.gemspec", __dir__))
    root = File.expand_path("..", __dir__)
    docs_files = spec.files.select { |path| path == "docs" || path.split("/").include?("docs") }

    assert_empty docs_files, "gemspec must not package docs/ (got #{docs_files.inspect})"
    refute_includes gemspec, "sourcey"
    refute_includes gemspec, "mcp-parser"
    refute File.exist?(File.join(root, "docs/mcp/package.json"))
    refute File.exist?(File.join(root, "docs/mcp/sourcey.config.ts"))
    refute File.exist?(File.join(root, "docs/mcp/server.snapshot.json"))
    assert_includes spec.files, "vendor/redoc/redoc.standalone.js"
    assert_includes spec.files, "vendor/redoc/LICENSE"
  end

  def test_homepage_is_this_repo
    gemspec = File.read(File.expand_path("../recording_studio_mcp.gemspec", __dir__))

    assert_includes gemspec, "https://github.com/bowerbird-app/RecordingStudio_MCP"
    refute_includes gemspec, "RecordingStudio_gem_template"
    refute_includes gemspec, "gem_template"
  end

  def test_cursor_environment_is_repo_managed_without_snapshot
    path = File.expand_path("../.cursor/environment.json", __dir__)
    json = JSON.parse(File.read(path))

    assert_equal "Recording Studio MCP", json["name"]
    assert_equal ".cursor/install.sh", json["install"]
    assert_equal ".cursor/start.sh", json["start"]
    refute json.key?("snapshot")
  end

  def test_cursor_install_fetches_skills_last_without_or_true
    install_script = File.read(File.expand_path("../.cursor/install.sh", __dir__))

    assert_includes install_script, "fetch-skills.sh"
    refute_includes install_script, 'fetch-skills.sh" || true'
    fetch_at = install_script.rindex(%r{"\$\{SCRIPT_DIR\}/fetch-skills\.sh"})
    complete_at = install_script.rindex("install.sh complete")
    assert_operator fetch_at, :<, complete_at
  end

  def test_dummy_gemfile_pins_live_github_tags
    gemfile = File.read(File.expand_path("dummy/Gemfile", __dir__))
    root_gemfile = File.read(File.expand_path("../Gemfile", __dir__))

    shared_pins = [
      gem_pin("recording_studio", "~> 7.8", "RecordingStudio", "v7.8.0"),
      gem_pin("recording_studio_accessible", "~> 0.58", "RecordingStudio_accessible", "v0.58.0"),
      gem_pin("recording_studio_admin", "~> 2.20", "RecordingStudio_admin", "v2.20.0"),
      gem_pin("recording_studio_api", "~> 1.25", "RecordingStudio_api", "v1.25.0"),
      gem_pin("recording_studio_attachable", "~> 0.34", "RecordingStudio_attachable", "v0.34.0"),
      gem_pin("recording_studio_cache", "~> 0.8", "RecordingStudio_cache", "v0.8.0"),
      gem_pin("recording_studio_icons", "~> 0.5", "RecordingStudio_icons", "v0.5.0"),
      gem_pin("recording_studio_logs", "~> 0.9", "RecordingStudio_logs", "v0.9.0"),
      gem_pin("recording_studio_metrics", "~> 0.10", "RecordingStudio_metrics", "v0.10.0"),
      gem_pin("recording_studio_moveable", "~> 6.1", "RecordingStudio_moveable", "v6.1.0"),
      gem_pin("recording_studio_oauth", "~> 0.26", "RecordingStudio_Oauth", "v0.26.0"),
      gem_pin("recording_studio_site_settings", "~> 0.7", "RecordingStudio_site_settings", "v0.7.0"),
      gem_pin("flat_pack", "~> 0.2", "flatpack", "v0.2.0")
    ]
    shared_pins.each do |pin|
      assert_includes gemfile, pin
      assert_includes root_gemfile, pin
    end
    trashable_pin = <<~PIN.chomp
      gem "recording_studio_trashable", "~> 1.3",
          github: "bowerbird-app/RecordingStudio_trashable",
          tag: "v1.3.0",
          require: false
    PIN
    assert_includes gemfile, trashable_pin
    assert_includes root_gemfile, trashable_pin
    root_switchable_pin = <<~PIN.chomp
      gem "recording_studio_root_switchable", "~> 0.17",
          github: "bowerbird-app/RecordingStudio_root_switchable",
          tag: "v0.17.0"
    PIN
    assert_includes gemfile, root_switchable_pin
    refute_includes gemfile, "cursor/recordable-metrics-hook-0fe9"
    refute_includes root_gemfile, "cursor/recordable-metrics-hook-0fe9"
    refute_includes gemfile, "recording_studio_mcp_ui"
    assert_includes gemfile, 'gem "puma", "8.1.2"'
    assert_includes gemfile, 'gem "msgpack", ">= 1.8.7"'
    refute_includes gemfile, "recording_studio_users"
    refute_includes gemfile, 'tag: "v0.5.4"'
    refute_includes gemfile, "relax_oauth_api_pin"
    refute_includes gemfile, "cursor/mcp-protected-resource-identity-607a"
    refute_includes gemfile, "ops-oauth-admin-connect-b6ce"
  end

  def test_does_not_ship_example_mixin_or_copied_core
    refute File.exist?(File.expand_path("../lib/recording_studio_mcp/capabilities/example.rb", __dir__))
    refute File.exist?(File.expand_path("../lib/recording_studio_mcp/hooks.rb", __dir__))
    refute File.exist?(File.expand_path("../lib/recording_studio_mcp/host_tool.rb", __dir__))
    refute File.exist?(File.expand_path("../script/relax_oauth_api_pin.rb", __dir__))
    refute File.exist?(File.expand_path("../lib/recording_studio_mcp/services/base_service.rb", __dir__))
    refute RecordingStudioMcp::Engine.respond_to?(:expose_access_roles_map)
  end

  def test_product_readme_is_not_the_template
    readme = File.read(File.expand_path("../README.md", __dir__))

    assert_includes readme, "Recording Studio MCP"
    assert_includes readme, "## MCP reference docs"
    assert_includes readme, "vendored Redoc"
    assert_includes readme, "Telemetry is off"
    refute_includes readme, "Sourcey"
    assert_includes readme, "## Version\n\n0.54.12\n"
    assert_includes readme, "Content-Security-Policy"
    assert_includes readme, "recording_studio_mcp_docs_for"
    assert_includes readme, "This gem ships no end-user product UI."
    assert_includes readme, "Staff admin is the MCP section when `recording_studio_admin` is mounted."
    refute_includes readme, "This gem ships no product UI."
    assert_includes readme, "Streamable HTTP"
    assert_includes readme, "WWW-Authenticate"
    assert_includes readme, "register_endpoint"
    assert_includes readme, "actions_for_ui"
    assert_includes readme, "draw_named_api_well_known"
    assert_includes readme, "/recording_studio_mcp/apis/operations"
    assert_includes readme, "/recording_studio_oauth/apis/operations/oauth/authorize"
    assert_includes readme, "RecordingStudioMetrics::Api.register!(api: :operations)"
    assert_includes readme, "/metrics/mcp_calls/"
    assert_includes readme, "RecordingStudioMcp::McpCopy.tool_names"
    assert_includes readme, "Catalog-only"
    refute_includes readme, "Internal template"
    refute_includes readme, "GemTemplate"
    refute_includes readme, "v3 declarations"
  end

  def test_engine_docs_views_are_the_only_erb
    erb_views = Dir[File.expand_path("../app/views/recording_studio_mcp/**/*.erb", __dir__)]
    root = File.expand_path("..", __dir__)
    relative = erb_views.map { |path| path.delete_prefix("#{root}/") }

    assert_equal [
      "app/views/recording_studio_mcp/mcp_docs/_redoc.html.erb",
      "app/views/recording_studio_mcp/mcp_docs/fullscreen.html.erb",
      "app/views/recording_studio_mcp/mcp_docs/show.html.erb"
    ].sort, relative.sort
  end

  def test_dummy_home_is_dummy_only
    view_source = File.read(File.expand_path("dummy/app/views/home/index.html.erb", __dir__))

    assert_includes view_source, "/recording_studio_mcp"
    refute_includes view_source, "Template Demo"
    refute_includes view_source, "bin/rename_gem"
  end

  private

  def gem_pin(name, requirement, repo, tag)
    %(gem "#{name}", "#{requirement}", github: "bowerbird-app/#{repo}", tag: "#{tag}")
  end
end
