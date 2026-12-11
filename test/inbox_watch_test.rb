# frozen_string_literal: true

require "test_helper"
require "base64"

class InboxWatchTest < Minitest::Test
  class MemoryStore
    attr_reader :rows

    def initialize
      @rows = []
    end

    def table_available?
      true
    end

    def find_by(id:)
      @rows.find { |row| row.id == id }
    end

    def where(**attrs)
      matched = @rows.select { |row| attrs.all? { |key, value| row.public_send(key) == value } }
      Object.new.tap { |relation| relation.define_singleton_method(:count) { matched.size } }
    end

    def create!(**attrs)
      row = Struct.new(*attrs.keys, keyword_init: true).new(**attrs)
      @rows << row
      row
    end
  end

  FakeActor = Struct.new(:id)
  FakeClient = Struct.new(:id)
  FakeRecording = Struct.new(:id, :recordable_type)
  FakeGrant = Struct.new(:api_client, :actor, :root_recording, :access_recording, :allowed_ids) do
    def accessible_recordings
      ids = allowed_ids
      Object.new.tap do |scope|
        scope.define_singleton_method(:exists?) { |id:| ids.include?(id) }
        scope.define_singleton_method(:find_by) { |id:| ids.include?(id) ? Object.new : nil }
      end
    end

    def authorized?(recording:, role:)
      actor.present? && recording.present? && role == :view
    end
  end

  def test_recording_updated_subscribe_still_requires_recording_id
    with_inbox_events do
      RecordingStudioMcp::CallbackVerifier.stub(:verify!, true) do
        result = call_subscribe(
          inbox_params.merge("name" => "recording.updated", "arguments" => {}),
          grant: own_grant
        )

        assert_equal(-32_602, result.body.dig(:error, :code))
        assert_equal "missing recording_id", result.body.dig(:error, :message)
      end
    end
  end

  def test_events_subscribe_to_own_inbox_needs_no_recording_uri
    with_inbox_events do
      RecordingStudioMcp::CallbackVerifier.stub(:verify!, true) do
        result = call_subscribe(inbox_params, grant: own_grant)

        refute result.body.key?(:error), result.body.inspect
        assert result.body.dig(:result, :id).present?
      end
    end
  end

  def test_events_subscribe_refuses_inbox_without_an_actor
    with_inbox_events do
      RecordingStudioMcp::CallbackVerifier.stub(:verify!, true) do
        result = call_subscribe(inbox_params, grant: own_grant.tap { |grant| grant.actor = nil })

        assert_equal(-32_602, result.body.dig(:error, :code))
        assert_equal "not authorized", result.body.dig(:error, :message)
      end
    end
  end

  def test_inbox_signal_reaches_only_the_matching_listener
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("inbox changed")
      RecordingStudioMcp.register_event("recording updated")
      mine = FakeActor.new("person-1")
      other = FakeActor.new("person-2")
      watching = open_inbox_listener(actor: mine, allowed_ids: [7])
      stranger = open_inbox_listener(actor: other, allowed_ids: [7])
      recording_only = open_recording_listener(actor: mine, allowed_ids: [7])

      RecordingStudioAccessible.stub(:authorized?, true) do
        RecordingStudioMcp.notify_inbox_changed(actor: mine)
      end

      payload = watching.shift_pending(timeout: 0)
      assert_equal "notifications/resources/updated", payload[:method]
      assert_equal "inbox://", payload.dig(:params, :uri)
      refute payload[:params].key?(:title)
      refute payload[:params].key?(:body)
      assert_nil stranger.shift_pending(timeout: 0)
      assert_nil recording_only.shift_pending(timeout: 0)
    end
  end

  def test_another_person_s_signal_does_not_push
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("inbox changed")
      watching = open_inbox_listener(actor: FakeActor.new("person-1"), allowed_ids: [7])

      RecordingStudioAccessible.stub(:authorized?, true) do
        RecordingStudioMcp.notify_inbox_changed(actor: FakeActor.new("person-2"))
      end

      assert_nil watching.shift_pending(timeout: 0)
    end
  end

  def test_recording_subscribe_and_recording_updated_are_unchanged
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("inbox changed")
      RecordingStudioMcp.register_event("recording updated")
      actor = FakeActor.new("person-1")
      inbox = open_inbox_listener(actor: actor, allowed_ids: [7])
      recording = open_recording_listener(actor: actor, allowed_ids: [7])

      RecordingStudioMcp::Notifier.recording_saved(
        Struct.new(:recording).new(FakeRecording.new(7, "Page"))
      )

      assert_equal "recording://7", recording.shift_pending(timeout: 0).dig(:params, :uri)
      assert_nil inbox.shift_pending(timeout: 0)
    end
  end

  def test_notify_inbox_changed_is_a_noop_when_unregistered
    with_isolated_mcp_configuration do
      watching = open_inbox_listener(actor: FakeActor.new("person-1"), allowed_ids: [7])

      RecordingStudioMcp.notify_inbox_changed(actor: FakeActor.new("person-1"))
      RecordingStudioMcp.notify_inbox_changed(actor: nil)

      assert_nil watching.shift_pending(timeout: 0)
    end
  end

  def test_inbox_changed_webhook_schema_has_no_recording_id
    with_isolated_mcp_configuration do
      RecordingStudioMcp.configuration.events_enabled = true
      RecordingStudioMcp.register_event("inbox changed")
      listed = RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 9, "method" => "events/list" },
        access_grant: own_grant
      )
      event = listed.body.dig(:result, :events).find { |entry| entry[:name] == "inbox.changed" }

      assert_equal "inbox.changed", event[:name]
      assert_equal({}, event[:inputSchema]["properties"])
      refute_includes Array(event[:inputSchema]["required"]), "recording_id"
      assert_equal %w[changed count event_ids], event[:payloadSchema]["required"]
      assert event[:payloadSchema]["properties"].key?("count")
      assert event[:payloadSchema]["properties"].key?("event_ids")
      assert_includes event[:description], "inbox tools"
      refute_includes event[:description].downcase, "access"
    end
  end

  def test_inbox_watch_uses_accessible_for_the_person_not_the_grant_owner
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("inbox changed")
      person = FakeActor.new("person-1")
      recording = FakeRecording.new("root-1", "Workspace")
      grant = FakeGrant.new(
        FakeClient.new("client-1"),
        person,
        recording,
        nil,
        ["rec-1"]
      )
      grant.define_singleton_method(:credential) { nil }
      grant.define_singleton_method(:authorized?) { |**| false }

      allowed = RecordingStudioAccessible.stub(:authorized?, lambda { |actor:, recording:, role:|
        actor.equal?(person) && recording.equal?(grant.root_recording) && role == :view
      }) do
        RecordingStudioMcp::Inbox.actor_may_watch?(grant, person)
      end

      assert allowed
    end
  end

  def test_grant_scoped_to_one_recording_refuses_inbox_watch_on_another
    with_isolated_mcp_configuration do
      RecordingStudioMcp.register_event("inbox changed")
      person = FakeActor.new("person-1")
      recording_a = FakeRecording.new("rec-a", "Page")
      recording_b = FakeRecording.new("rec-b", "Page")
      grant = FakeGrant.new(
        FakeClient.new("client-1"),
        person,
        recording_b,
        nil,
        [recording_a.id]
      )
      grant.define_singleton_method(:credential) { Object.new }
      grant.define_singleton_method(:in_scope?) { |recording, *| allowed_ids.include?(recording.id) }
      grant.define_singleton_method(:authorized?) do |recording:, role:|
        in_scope?(recording) && role == :view
      end

      allowed = RecordingStudioAccessible.stub(:authorized?, lambda { |actor:, recording:, role:|
        actor.equal?(person) && recording.equal?(recording_b) && role == :view
      }) do
        RecordingStudioMcp::Inbox.actor_may_watch?(grant, person)
      end

      refute allowed
    end
  end

  def test_install_inbox_is_idempotent
    with_isolated_mcp_configuration do
      RecordingStudioMcp::Events.install_inbox!
      RecordingStudioMcp::Events.install_inbox!

      names = RecordingStudioMcp.configuration.event_catalog.map(&:name)
      assert_equal ["inbox changed"], names
    end
  end

  private

  def with_inbox_events(&)
    with_isolated_mcp_configuration do
      RecordingStudioMcp.configuration.events_enabled = true
      RecordingStudioMcp.register_event("inbox changed")
      RecordingStudioMcp.register_event("recording updated")
      RecordingStudioAccessible.stub(:authorized?, true, &)
    end
  end

  def own_grant
    FakeGrant.new(
      FakeClient.new("client-1"),
      FakeActor.new("person-1"),
      FakeRecording.new("root-1", "Workspace"),
      nil,
      ["rec-1"]
    )
  end

  def inbox_params
    {
      "name" => "inbox.changed",
      "arguments" => {},
      "delivery" => {
        "mode" => "webhook",
        "url" => "https://receiver.example.test/mcp_event_receiver",
        "secret" => "whsec_#{Base64.strict_encode64('a' * 32)}"
      },
      "cursor" => nil
    }
  end

  def call_subscribe(params, grant:)
    store = MemoryStore.new
    RecordingStudioMcp::EventRpc.stub(:records, store) do
      RecordingStudioMcp::Protocol.handle(
        { "jsonrpc" => "2.0", "id" => 2, "method" => "events/subscribe", "params" => params },
        access_grant: grant
      )
    end
  end

  def open_inbox_listener(actor:, allowed_ids:)
    grant = FakeGrant.new(FakeClient.new("client-1"), actor, FakeRecording.new("root-1", "Workspace"), nil, allowed_ids)
    connection = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
    connection.subscribe("inbox://")
    connection
  end

  def open_recording_listener(actor:, allowed_ids:)
    grant = FakeGrant.new(FakeClient.new("client-1"), actor, FakeRecording.new("root-1", "Workspace"), nil, allowed_ids)
    connection = RecordingStudioMcp::Connections.open(protocol_version: "2025-06-18", access_grant: grant)
    connection.subscribe("recording://7")
    connection
  end
end
