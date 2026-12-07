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
        return
      end

      deliver(subscription, recording_id, event_id)
    end

    private

    def deliver(subscription, recording_id, event_id)
      body = WebhookDispatch.body_for(
        subscription: subscription, recording_id: recording_id, event_id: event_id
      )
      return if body.nil?

      WebhookDelivery.call(subscription: subscription, body: body, event_id: event_id)
    end

    def inbox_actor(type_name, id)
      return if type_name.blank? || id.blank?

      type_name.constantize.find_by(id: id)
    rescue NameError, ArgumentError
      nil
    end
  end
end
