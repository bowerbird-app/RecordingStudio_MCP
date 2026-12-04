# frozen_string_literal: true

module RecordingStudioMcp
  module Fanout
    module_function

    def publish(event_name:, recording_id: nil, recording: nil, actor: nil)
      WebhookDispatch.enqueue(
        event_name: event_name, recording_id: recording_id, recording: recording, actor: actor
      )
      deliver(event_name: event_name, recording_id: recording_id, recording: recording, actor: actor)
    end

    def deliver(event_name:, recording_id:, recording:, actor:)
      if PostgresBus.enabled? && PostgresBus.listening?
        PostgresBus.publish(event_name: event_name, recording_id: recording_id, actor: actor)
      else
        Notifier.deliver_local(
          event_name: event_name, recording_id: recording_id, recording: recording, actor: actor
        )
      end
    end
    private_class_method :deliver
  end
end
