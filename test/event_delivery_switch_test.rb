# frozen_string_literal: true

require "test_helper"

class EventDeliverySwitchTest < Minitest::Test
  def test_enabled_when_the_settings_table_is_missing
    with_missing_settings_table do
      assert RecordingStudioMcp::EventDeliverySwitch.enabled?
      RecordingStudioMcp::EventDeliverySwitch.disable!
      assert RecordingStudioMcp::EventDeliverySwitch.enabled?
    end
  end

  def test_boot_time_events_enabled_stays_the_enqueue_gate
    previous = RecordingStudioMcp.configuration.events_enabled
    called = false
    RecordingStudioMcp.configuration.events_enabled = false
    RecordingStudioMcp::WebhookDispatch.stub(:ready?, -> { called = true }) do
      RecordingStudioMcp::WebhookDispatch.enqueue(event_name: "inbox changed", actor: Object.new)
    end
    refute called
  ensure
    RecordingStudioMcp.configuration.events_enabled = previous
  end

  private

  def with_missing_settings_table(&)
    if RecordingStudioMcp.const_defined?(:EventDeliverySetting)
      RecordingStudioMcp::EventDeliverySetting.stub(:table_available?, false, &)
    else
      stub = Module.new do
        def self.table_available?
          false
        end

        def self.deliveries_enabled?
          true
        end

        def self.disable!; end

        def self.enable!; end
      end
      RecordingStudioMcp.const_set(:EventDeliverySetting, stub)
      yield
      RecordingStudioMcp.send(:remove_const, :EventDeliverySetting)
    end
  end
end
