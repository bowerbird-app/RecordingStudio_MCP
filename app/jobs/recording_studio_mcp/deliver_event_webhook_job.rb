# frozen_string_literal: true

module RecordingStudioMcp
  class DeliverEventWebhookJob < ActiveJob::Base
    queue_as :recording_studio_mcp_events

    retry_on TransientWebhookFailure, wait: :polynomially_longer, attempts: 5

    def perform(**args)
      subscription = EventSubscription.find_by(id: args.fetch(:subscription_id))
      return if skip_delivery?(subscription, args)

      EventDelivery::JobRun.new(subscription, args.compact).run
    end

    private

    def skip_delivery?(subscription, args)
      actor = inbox_actor(args[:actor_type], args[:actor_id])
      reason = WebhookDispatch.delivery_skip_reason(
        subscription: subscription, recording_id: args[:recording_id], actor: actor
      )
      return false if reason.nil?

      WebhookDispatch.skip!(subscription, reason)
      EventDeliveryWindow.discard_pending(args.fetch(:subscription_id))
      true
    end

    def inbox_actor(type_name, id)
      return if type_name.blank? || id.blank?

      type_name.constantize.find_by(id: id)
    rescue NameError, ArgumentError
      nil
    end
  end
end
