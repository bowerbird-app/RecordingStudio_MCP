# frozen_string_literal: true

module RecordingStudioMcp
  # Inbox watch is a connected-account event, not a recording resource.
  # Subscribe with `inbox://` on the listen stream, or `events/subscribe` to
  # `inbox.changed` with no recording id. When Notifications is installed,
  # InboxObserver listens on Core `after_service` for newly stored inbox rows.
  module Inbox
    URI = "inbox://"
    VIEW_ROLE = :view

    module_function

    def uri?(value)
      value.to_s == URI
    end

    def event?(name)
      name.to_s == Events::INBOX_CHANGED
    end

    def webhook_event?(name)
      name.to_s == Events::INBOX_CHANGED_WEBHOOK_NAME
    end

    def registered?
      RecordingStudioMcp.event_registered?(Events::INBOX_CHANGED)
    end

    def watchable?(access_grant)
      return false unless registered?

      authorized?(access_grant)
    end

    def actor_for(access_grant)
      return unless access_grant.respond_to?(:actor)

      actor = access_grant.actor
      actor if present_actor?(actor)
    end

    def same_actor?(left, right)
      return false unless present_actor?(left) && present_actor?(right)
      return true if left.equal?(right)
      return false unless left.instance_of?(right.class)

      left.id.to_s == right.id.to_s
    end

    def authorized?(access_grant)
      actor_may_watch?(access_grant, actor_for(access_grant))
    end

    def actor_may_watch?(access_grant, actor)
      recording = recording_for(access_grant)
      return false if actor.nil? || recording.nil?

      watch_allowed?(access_grant, actor, recording)
    rescue StandardError
      false
    end

    def watch_allowed?(access_grant, actor, recording)
      return false unless defined?(RecordingStudioAccessible)
      return false unless RecordingStudioAccessible.authorized?(actor: actor, recording: recording, role: VIEW_ROLE)
      return true unless grant_scope_applies?(access_grant)

      access_grant.authorized?(recording: recording, role: VIEW_ROLE)
    end
    private_class_method :watch_allowed?

    def grant_scope_applies?(access_grant)
      return false unless access_grant.respond_to?(:authorized?)
      return false if access_grant.respond_to?(:credential) && access_grant.credential.nil?

      true
    end
    private_class_method :grant_scope_applies?

    def recording_for(access_grant)
      return unless access_grant

      if access_grant.respond_to?(:root_recording) && access_grant.root_recording
        access_grant.root_recording
      elsif access_grant.respond_to?(:access_recording)
        access_grant.access_recording
      end
    end
    private_class_method :recording_for

    def present_actor?(actor)
      actor.respond_to?(:id) && actor.id.present?
    end
    private_class_method :present_actor?
  end
end
