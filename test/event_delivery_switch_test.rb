# frozen_string_literal: true

require "test_helper"

class EventDeliverySwitchTest < Minitest::Test
  def test_enabled_when_the_settings_table_is_missing
    assert RecordingStudioMcp::EventDeliverySwitch.enabled?
    RecordingStudioMcp::EventDeliverySwitch.disable!
    assert RecordingStudioMcp::EventDeliverySwitch.enabled?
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
end
