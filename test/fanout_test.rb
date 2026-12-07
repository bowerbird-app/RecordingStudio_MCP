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

  def teardown
    RecordingStudioMcp::PostgresBus.stop!
    super
  end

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
      local = []
      raw = idle_raw_connection
      listen_connection = Object.new
      listen_connection.define_singleton_method(:execute) { |_| }
      listen_connection.define_singleton_method(:raw_connection) { raw }
      listen_connection.define_singleton_method(:active?) { true }

      with_listen_thread(listen_connection) do
        wait_until_listening
        assert RecordingStudioMcp::PostgresBus.listening?

        capture_fanout(published, local) do
          RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 11)
        end
      end

      assert_equal [["recording updated", 11, nil]], published
      assert_empty local
    end
  end

  def test_listen_ready_snapshot_keeps_local_delivery_if_listen_finishes_during_notify
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      local = []
      listen_started = Queue.new
      allow_listen = Queue.new
      listen_connection = gated_listen_connection(idle_raw_connection, listen_started, allow_listen)

      with_listen_thread(listen_connection) do
        listen_started.pop
        refute RecordingStudioMcp::PostgresBus.listening?
        assert RecordingStudioMcp::PostgresBus.started?

        RecordingStudioMcp::PostgresBus.stub(:publish, lambda { |event_name:, recording_id: nil, actor: nil|
          published << [event_name, recording_id, actor]
          allow_listen << true
          wait_until_listening
          assert RecordingStudioMcp::PostgresBus.listening?
        }) do
          RecordingStudioMcp::Notifier.stub(:deliver_local, lambda { |**kwargs|
            local << kwargs
          }) do
            RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 12)
          end
        end
      end

      assert_equal [["recording updated", 12, nil]], published
      refute_empty local
      assert_equal "recording updated", local.first[:event_name]
      assert_equal 12, local.first[:recording_id]
    end
  end

  def test_postgres_notifies_and_delivers_locally_until_listen_ready
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      local = []
      listen_started = Queue.new
      allow_listen = Queue.new
      listen_connection = gated_listen_connection(idle_raw_connection, listen_started, allow_listen)

      with_listen_thread(listen_connection) do
        listen_started.pop
        refute RecordingStudioMcp::PostgresBus.listening?
        assert RecordingStudioMcp::PostgresBus.started?

        capture_fanout(published, local) do
          RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 12)
        end

        refute RecordingStudioMcp::PostgresBus.listening?
        allow_listen << true
        wait_until_listening
      end

      assert_equal [["recording updated", 12, nil]], published
      refute_empty local
      assert_equal "recording updated", local.first[:event_name]
      assert_equal 12, local.first[:recording_id]
    end
  end

  def test_reconnect_gap_notifies_and_delivers_locally
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      local = []
      wait_calls = 0
      listen_opens = 0
      opens_mutex = Mutex.new
      allow_second_listen = Queue.new
      raw = Object.new
      raw.define_singleton_method(:wait_for_notify) do |*_args|
        wait_calls += 1
        raise IOError, "stream closed in another thread" if wait_calls == 1

        sleep 0.05
      end
      listen_connection = Object.new
      listen_connection.define_singleton_method(:execute) do |sql|
        next unless sql.to_s.start_with?("LISTEN")

        count = opens_mutex.synchronize { listen_opens += 1 }
        allow_second_listen.pop if count >= 2
      end
      listen_connection.define_singleton_method(:raw_connection) { raw }
      listen_connection.define_singleton_method(:active?) { true }

      RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
        RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
          RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
            RecordingStudioMcp::PostgresBus.stub(:interruptible_sleep, ->(*) {}) do
              ActiveRecord::Base.stub(:connection_pool, stub_pool(listen_connection)) do
                RecordingStudioMcp::PostgresBus.start!
                wait_until(message: "second LISTEN blocked") do
                  opens_mutex.synchronize { listen_opens >= 2 }
                end
                refute RecordingStudioMcp::PostgresBus.listening?
                assert RecordingStudioMcp::PostgresBus.started?

                capture_fanout(published, local) do
                  RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 13)
                end
              ensure
                allow_second_listen << true
              end
            end
          end
        end
      end

      assert_equal [["recording updated", 13, nil]], published
      refute_empty local
      assert_equal "recording updated", local.first[:event_name]
      assert_equal 13, local.first[:recording_id]
    end
  end

  def test_never_started_bus_stays_local_only
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("recording updated")
      published = []
      local = []

      RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
        RecordingStudioMcp::PostgresBus.stub(:start_allowed?, false) do
          refute RecordingStudioMcp::PostgresBus.started?
          refute RecordingStudioMcp::PostgresBus.listening?

          capture_fanout(published, local) do
            RecordingStudioMcp::Fanout.publish(event_name: "recording updated", recording_id: 14)
          end
        end
      end

      assert_empty published
      refute_empty local
      assert_equal "recording updated", local.first[:event_name]
      assert_equal 14, local.first[:recording_id]
    end
  end

  def test_bad_listen_payload_is_ignored
    RecordingStudioMcp::PostgresBus.handle_payload("not-json")
    RecordingStudioMcp::PostgresBus.handle_payload({ "event" => "", "id" => "" }.to_json)
  end

  def test_start_is_a_noop_when_postgres_is_disabled
    RecordingStudioMcp::PostgresBus.stub(:enabled?, false) do
      RecordingStudioMcp::PostgresBus.start!
      refute RecordingStudioMcp::PostgresBus.started?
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

  private

  def with_listen_thread(listen_connection)
    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          ActiveRecord::Base.stub(:connection_pool, stub_pool(listen_connection)) do
            RecordingStudioMcp::PostgresBus.start!
            yield
          end
        end
      end
    end
  ensure
    RecordingStudioMcp::PostgresBus.stop!
  end

  def capture_fanout(published, local, &block)
    RecordingStudioMcp::PostgresBus.stub(:publish, lambda { |event_name:, recording_id: nil, actor: nil|
      published << [event_name, recording_id, actor]
    }) do
      RecordingStudioMcp::Notifier.stub(:deliver_local, lambda { |**kwargs|
        local << kwargs
      }, &block)
    end
  end
end
