# frozen_string_literal: true

module RecordingStudioMcp
  class DeliverEventWebhookJob < ActiveJob::Base
    queue_as :recording_studio_mcp_events

    retry_on TransientWebhookFailure, wait: :polynomially_longer, attempts: 5

    def perform(subscription_id:, event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      subscription = EventSubscription.find_by(id: subscription_id)
      actor = inbox_actor(actor_type, actor_id)
      reason = WebhookDispatch.delivery_skip_reason(
        subscription: subscription, recording_id: recording_id, actor: actor
      )
      if reason
        WebhookDispatch.skip!(subscription, reason)
        delivery_window&.discard_pending(subscription_id)
        return
      end

      deliver_claimed(subscription, recording_id, event_id, actor_type, actor_id)
    end

    private

    def deliver_claimed(subscription, recording_id, event_id, actor_type, actor_id)
      window = delivery_window
      unless EventDeliverySwitch.enabled?
        window&.unschedule(subscription.id)
        return
      end
      unless window
        deliver(subscription, recording_id, event_id)
        return
      end

      taken = window.take_for_job(subscription.id)
      case taken
      when window::LEGACY
        deliver(subscription, recording_id, event_id)
      when window::EMPTY
        nil
      when window::PAUSED
        window.unschedule(subscription.id)
      when Array
        defer(subscription.id, recording_id, event_id, actor_type, actor_id, taken.last)
      else
        post_window(subscription, taken, recording_id, event_id)
      end
    end

    def post_window(subscription, window, recording_id, event_id)
      posted_id = window.snapshot_latest_event_id.presence || event_id
      posted_recording = window.recording_id.presence || recording_id
      begin
        deliver(
          subscription,
          posted_recording,
          posted_id,
          count: window.snapshot_count,
          event_ids: window.snapshot_event_ids
        )
        delivery_window.enqueue_follow_up(window) if window.mark_posted!.positive?
      rescue TransientWebhookFailure
        window.release_claim!
        raise
      end
    end

    def defer(subscription_id, recording_id, event_id, actor_type, actor_id, wait)
      seconds = [wait.to_i, 1].max
      self.class.set(wait: seconds).perform_later(
        **{
          subscription_id: subscription_id,
          recording_id: recording_id,
          event_id: event_id,
          actor_type: actor_type,
          actor_id: actor_id
        }.compact
      )
    end

    def deliver(subscription, recording_id, event_id, count: nil, event_ids: nil)
      body = WebhookDispatch.body_for(
        subscription: subscription,
        recording_id: recording_id,
        event_id: event_id,
        count: count,
        event_ids: event_ids
      )
      return if body.nil?

      WebhookDelivery.call(subscription: subscription, body: body, event_id: event_id)
    end

    def delivery_window
      RecordingStudioMcp.const_get(:EventDeliveryWindow)
    rescue NameError
      nil
    end

    def inbox_actor(type_name, id)
      return if type_name.blank? || id.blank?

      type_name.constantize.find_by(id: id)
    rescue NameError, ArgumentError
      nil
    end
  end
end
