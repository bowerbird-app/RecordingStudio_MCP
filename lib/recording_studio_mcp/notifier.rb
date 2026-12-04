# frozen_string_literal: true

module RecordingStudioMcp
  module Notifier
    module_function

    def recording_saved(event)
      recording = recording_from(event)
      return if recording.nil?

      RecordingStudioMcp.configuration.event_catalog.each do |registration|
        next unless registration.built_in_save?
        next unless registration.matches_recording?(recording)

        Fanout.publish(event_name: registration.name, recording_id: recording.id, recording: recording)
      end
    end

    def notify_named(name, recording:)
      registration = RecordingStudioMcp.configuration.event_catalog.fetch(name)
      raise ArgumentError, "unregistered event: #{name}" if registration.nil?
      raise ArgumentError, "recording is required" if recording.nil?
      return unless registration.matches_recording?(recording)

      Fanout.publish(event_name: registration.name, recording_id: recording.id, recording: recording)
    end

    def notify_inbox(actor)
      return if actor.nil?
      return unless Inbox.registered?

      Fanout.publish(event_name: Events::INBOX_CHANGED, actor: actor)
    end

    def deliver_local(event_name:, recording_id: nil, recording: nil, actor: nil)
      return deliver_inbox(actor) if Inbox.event?(event_name)

      loaded = recording_for_delivery(event_name, recording_id, recording)
      return if loaded.nil?

      uri = Resources.uri_for(loaded)
      access = DispatchAccess.new
      Connections.each { |connection| enqueue_if_watching(connection, uri, loaded, access) }
    end

    def recording_for_delivery(event_name, recording_id, recording)
      return unless RecordingStudioMcp.event_registered?(event_name)

      loaded = recording || find_recording(recording_id)
      return if loaded.nil?

      registration = RecordingStudioMcp.configuration.event_catalog.fetch(event_name)
      loaded if registration&.matches_recording?(loaded)
    end
    private_class_method :recording_for_delivery

    def enqueue_if_watching(connection, uri, recording, access)
      return unless connection.subscribed?(uri)
      return unless access.allowed?(connection.access_grant, recording, uri: uri)

      connection.try_enqueue_updated(uri)
    rescue StandardError
      connection.finish!
    end
    private_class_method :enqueue_if_watching

    def deliver_inbox(actor)
      return if actor.nil?
      return unless Inbox.registered?

      Connections.each { |connection| enqueue_inbox(connection, actor) }
    end
    private_class_method :deliver_inbox

    def enqueue_inbox(connection, actor)
      return unless connection.subscribed?(Inbox::URI)

      grant = connection.access_grant
      return unless Inbox.same_actor?(Inbox.actor_for(grant), actor)
      return unless Inbox.authorized?(grant)

      connection.try_enqueue_updated(Inbox::URI)
    rescue StandardError
      connection.finish!
    end
    private_class_method :enqueue_inbox

    def recording_from(event)
      return event.recording if event.respond_to?(:recording) && event.recording
      return unless event.respond_to?(:recording_id) && event.recording_id

      find_recording(event.recording_id)
    end
    private_class_method :recording_from

    def find_recording(recording_id)
      return unless defined?(RecordingStudio::Recording)

      RecordingStudio::Recording.find_by(id: recording_id)
    end
    private_class_method :find_recording
  end
end
