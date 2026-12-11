# frozen_string_literal: true

require "test_helper"

class ConfigurationTest < Minitest::Test
  def setup
    @configuration = RecordingStudioMcp::Configuration.new
  end

  def test_defaults
    assert_equal "/recording_studio_mcp", @configuration.mcp_mount_path
    assert_equal "/.well-known/oauth-protected-resource/recording_studio_mcp",
                 @configuration.oauth_protected_resource_path
    assert_equal "/recording_studio_oauth", @configuration.oauth_engine_mount_path
    assert_equal "2025-06-18", @configuration.protocol_version
    assert_equal(
      %w[2025-03-26 2025-06-18 2025-11-25 2026-07-28],
      RecordingStudioMcp::Configuration::SUPPORTED_PROTOCOL_VERSIONS
    )
    assert_equal [], @configuration.allowed_origins
    assert_nil @configuration.instructions_suffix
    assert_nil @configuration.describe_payload
    assert_nil @configuration.skill_policy
    assert_includes @configuration.to_h.keys, :mcp_mount_path
    assert_includes @configuration.to_h.keys, :instructions_suffix
    assert_includes @configuration.to_h.keys, :describe_payload
    assert_includes @configuration.to_h.keys, :skill_policy
    assert_nil @configuration.to_h[:instructions_suffix]
    assert_nil @configuration.to_h[:describe_payload]
    assert_nil @configuration.to_h[:skill_policy]
    assert_equal false, @configuration.events_enabled
    assert_equal 24.hours, @configuration.event_subscription_ttl
    assert_equal 50, @configuration.event_subscriptions_per_principal
    assert_nil @configuration.event_callback_host_allowed
    assert_equal 2.seconds, @configuration.event_coalesce_window
    assert_equal 12, @configuration.event_deliveries_per_subscription
    assert_equal 1.minute, @configuration.event_delivery_period
    assert_nil @configuration.catalog_metric_resources
    assert_nil @configuration.to_h[:catalog_metric_resources]
    assert_nil @configuration.list_parent_id_types
    assert_nil @configuration.to_h[:list_parent_id_types]
    assert_equal 100, @configuration.resources_page_size
    assert_equal 100, @configuration.to_h[:resources_page_size]
    assert_instance_of ActiveSupport::Duration, @configuration.usage_log_retention
    assert_equal 30.days, @configuration.usage_log_retention
    assert_equal 30.days, @configuration.to_h[:usage_log_retention]
    assert_includes @configuration.to_h.keys, :events_enabled
    assert_includes @configuration.to_h.keys, :event_coalesce_window
    assert_includes @configuration.to_h.keys, :event_deliveries_per_subscription
    assert_includes @configuration.to_h.keys, :event_delivery_period
    refute_includes @configuration.to_h.keys, :skill_catalog
    refute_includes @configuration.to_h.keys, :event_catalog
    refute_respond_to @configuration, :skill_catalog=
    refute_respond_to @configuration, :event_catalog=
    assert @configuration.event_catalog.empty?
    assert_equal false, @configuration.documentation_enabled
    assert_nil @configuration.documentation_access
    assert_nil @configuration.documentation_layout_name
    assert_equal false, @configuration.to_h[:documentation_enabled]
    assert_nil @configuration.to_h[:documentation_access]
  end

  def test_validate_requires_access_when_documentation_is_enabled
    error = assert_raises(ArgumentError) do
      @configuration.documentation_enabled = true
      @configuration.validate!
    end
    assert_includes error.message, "documentation_access"

    @configuration.documentation_access = :authenticated
    assert_nil @configuration.validate!

    @configuration.documentation_access = ->(**) { true }
    assert_nil @configuration.validate!
  end

  def test_merge_updates_known_attributes
    @configuration.merge!(
      oauth_protected_resource_path: "/.well-known/oauth-protected-resource/mcp",
      mcp_mount_path: "/mcp",
      protocol_version: "2025-03-26",
      allowed_origins: ["https://assistant.example"],
      instructions_suffix: "Fetch item detail before you draw a screen.",
      describe_payload: ->(payload, **) { payload },
      skill_policy: ->(skill:, access_grant:) { skill && access_grant },
      catalog_metric_resources: [:widgets, "widgets"],
      list_parent_id_types: [:Page, "Page"],
      usage_log_retention: 45.days
    )

    assert_equal "/.well-known/oauth-protected-resource/mcp", @configuration.oauth_protected_resource_path
    assert_equal "/mcp", @configuration.mcp_mount_path
    assert_equal "2025-03-26", @configuration.protocol_version
    assert_equal ["https://assistant.example"], @configuration.allowed_origins
    assert_equal "Fetch item detail before you draw a screen.", @configuration.instructions_suffix
    assert_equal "Fetch item detail before you draw a screen.", @configuration.to_h[:instructions_suffix]
    assert @configuration.describe_payload.respond_to?(:call)
    assert_same @configuration.describe_payload, @configuration.to_h[:describe_payload]
    assert @configuration.skill_policy.respond_to?(:call)
    assert_same @configuration.skill_policy, @configuration.to_h[:skill_policy]
    assert_equal ["widgets"], @configuration.catalog_metric_resources
    assert_equal ["widgets"], @configuration.to_h[:catalog_metric_resources]
    assert_equal ["Page"], @configuration.list_parent_id_types
    assert_equal ["Page"], @configuration.to_h[:list_parent_id_types]
    assert_equal 45.days, @configuration.usage_log_retention
    assert_equal 45.days, @configuration.to_h[:usage_log_retention]
  end

  def test_usage_log_retention_must_be_a_positive_duration
    [nil, 0, 0.days, -2.days, 30, "30.days", :indefinite].each do |retention|
      @configuration.usage_log_retention = retention
      error = assert_raises(ArgumentError) { @configuration.validate! }
      assert_includes error.message, "usage_log_retention must be a positive duration"
    end

    @configuration.usage_log_retention = 45.days
    assert_nil @configuration.validate!
    assert_equal 45.days, @configuration.usage_log_retention
  end

  def test_event_delivery_limits_must_be_durations_and_a_non_negative_integer
    @configuration.event_coalesce_window = 5
    error = assert_raises(ArgumentError) { @configuration.validate! }
    assert_includes error.message, "event_coalesce_window"

    @configuration.event_coalesce_window = 0.seconds
    @configuration.event_delivery_period = 0.seconds
    error = assert_raises(ArgumentError) { @configuration.validate! }
    assert_includes error.message, "event_delivery_period"

    @configuration.event_delivery_period = 1.minute
    @configuration.event_deliveries_per_subscription = -1
    error = assert_raises(ArgumentError) { @configuration.validate! }
    assert_includes error.message, "event_deliveries_per_subscription"

    @configuration.event_deliveries_per_subscription = 0
    @configuration.event_coalesce_window = 2.seconds
    assert_nil @configuration.validate!
  end

  def test_resources_page_size_must_be_a_positive_integer
    @configuration.resources_page_size = 25
    assert_equal 25, @configuration.resources_page_size

    @configuration.resources_page_size = "40"
    assert_equal 40, @configuration.resources_page_size
    assert_equal 40, @configuration.to_h[:resources_page_size]

    [0, -3, "0", "40.5", "many", nil, 2.5].each do |value|
      assert_raises(ArgumentError) { @configuration.resources_page_size = value }
    end
    assert_equal 40, @configuration.resources_page_size
  end

  def test_merge_ignores_unknown_keys
    @configuration.merge!(unknown_key: "ignored", protocol_version: "2025-03-26")

    refute_respond_to @configuration, :unknown_key
    assert_equal "2025-03-26", @configuration.protocol_version
  end

  def test_merge_with_non_enumerable_is_noop
    @configuration.merge!(nil)

    assert_equal "/.well-known/oauth-protected-resource/recording_studio_mcp",
                 @configuration.oauth_protected_resource_path
  end
end
