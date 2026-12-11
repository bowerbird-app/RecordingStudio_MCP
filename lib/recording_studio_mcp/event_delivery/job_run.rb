# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    class JobRun
      def initialize(subscription, args)
        @subscription = subscription
        @args = args
      end

      def run
        unless EventDeliveryWindow.table_available?
          post_legacy
          return
        end

        handle(EventDeliveryWindow.take_for_job(@subscription.id))
      end

      private

      def handle(taken)
        case taken
        when :legacy then post_legacy
        when :empty then nil
        when :paused then EventDeliveryWindow.unschedule(@subscription.id)
        when Array then defer(taken.last)
        else post_claimed(taken)
        end
      end

      def post_legacy
        post(@args[:recording_id], @args[:event_id])
      end

      def post_claimed(window)
        posted_id = window.snapshot_latest_event_id.presence || @args[:event_id]
        posted_recording = window.recording_id.presence || @args[:recording_id]
        post(posted_recording, posted_id, count: window.snapshot_count, event_ids: window.snapshot_event_ids)
        Enqueue.follow_up(window) if Claim.new(window).mark_posted!.positive?
      rescue TransientWebhookFailure
        Claim.new(window).release!
        raise
      end

      def defer(wait)
        delay = [wait.to_f, 1].max
        DeliverEventWebhookJob.set(wait: delay).perform_later(**@args)
      rescue StandardError
        EventDeliveryWindow.unschedule(@subscription.id)
        raise
      end

      def post(recording_id, event_id, count: nil, event_ids: nil)
        body = WebhookDispatch.body_for(
          subscription: @subscription,
          recording_id: recording_id,
          event_id: event_id,
          count: count,
          event_ids: event_ids
        )
        return if body.nil?

        WebhookDelivery.call(subscription: @subscription, body: body, event_id: event_id)
      end
    end
  end
end
