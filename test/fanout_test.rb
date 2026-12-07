# frozen_string_literal: true

require "test_helper"

class FanoutTest < Minitest::Test
  FakeGrant = Struct.new(:allowed_ids) do
    def accessible_recordings
      ids = allowed_ids
      Object.new.tap do |scope|
        scope.define_singleton_method(:exists?) { |id:| ids.include?(id) }
        scope.define_singleton_method(:find_by) { |id:| ids.include?(id) ? Object.new : nil }
      end
    end
  end

  FakeRecording = Struct.new(:id, :recordable_type)

  def test_non_postgres_delivers_in_process
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      grant = FakeGrant.new([4])
      connection = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
      connection.subscribe("recording://4")

      RecordingStudioMcp::Notifier.stub(:find_recording, FakeRecording.new(4, "Page")) do
        RecordingStudioMcp::PostgresBus.stub(:enabled?, false) do
          RecordingStudioMcp::Fanout.publish(
            event_name: "recording updated",
            recording_id: 4,
            recording: FakeRecording.new(4, "Page")
          )
        end
      end

      assert_equal "recording://4", connection.shift_pending(timeout: 0).dig(:params, :uri)
    end
  end

  def test_postgres_path_notifies_without_local_enqueue
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
        RecordingStudioMcp::PostgresBus.stub(:listening?, true) do
          RecordingStudioMcp::PostgresBus.stub(:publish, lambda { |event_name:, recording_id: nil, actor: nil|
            published << [event_name, recording_id, actor]
          }) do
            RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 11)
          end
        end
      end

      assert_equal [["recording updated", 11, nil]], published
    end
  end

  def test_postgres_notifies_and_delivers_locally_until_listen_ready
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      local = []
      RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
        RecordingStudioMcp::PostgresBus.stub(:listening?, false) do
          RecordingStudioMcp::PostgresBus.stub(:publish, lambda { |event_name:, recording_id: nil, actor: nil|
            published << [event_name, recording_id, actor]
          }) do
            RecordingStudioMcp::Notifier.stub(:deliver_local, lambda { |**kwargs|
              local << kwargs
            }) do
              RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 12)
            end
          end
        end
      end

      assert_equal [["recording updated", 12, nil]], published
      assert_equal "recording updated", local.first[:event_name]
      assert_equal 12, local.first[:recording_id]
    end
  end

  def test_bad_listen_payload_is_ignored
    RecordingStudioMcp::PostgresBus.handle_payload("not-json")
    RecordingStudioMcp::PostgresBus.handle_payload({ "event" => "", "id" => "" }.to_json)
  end

  def test_start_is_a_noop_when_postgres_is_disabled
    RecordingStudioMcp::PostgresBus.stub(:enabled?, false) do
      RecordingStudioMcp::PostgresBus.start!
      refute RecordingStudioMcp::PostgresBus.listening?
    end
  end

  def test_listen_payload_rechecks_access_and_local_subscribers
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      grant = FakeGrant.new([5])
      connection = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
      connection.subscribe("recording://5")

      RecordingStudioMcp::Notifier.stub(:find_recording, FakeRecording.new(5, "Page")) do
        RecordingStudioMcp::PostgresBus.handle_payload({ "event" => "recording updated", "id" => "5" }.to_json)
      end

      assert_equal "recording://5", connection.shift_pending(timeout: 0).dig(:params, :uri)
    end
  end
end
