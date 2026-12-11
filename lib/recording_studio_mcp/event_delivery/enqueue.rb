# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    module Enqueue
      module_function

      def call(**args)
        return perform(args, wait: 0) unless EventDeliveryWindow.table_available?

        result = EventDeliveryWindow.absorb(**args)
        dispatch(result, args)
      end

      def follow_up(row)
        perform(job_args(row), wait: EventDeliveryWindow.coalesce_wait)
      end

      def recover_pending!
        return unless EventDeliveryWindow.table_available?
        return unless EventDeliverySetting.deliveries_enabled?

        EventDeliveryWindow.recoverable.find_each { |row| schedule_row(row) }
      end

      def dispatch(result, args)
        case result
        when :schedule then perform(args, wait: EventDeliveryWindow.coalesce_wait)
        when :paused, :pending then nil
        else perform(args, wait: 0)
        end
      rescue StandardError
        EventDeliveryWindow.unschedule(args[:subscription_id]) if result == :schedule
        raise
      end
      private_class_method :dispatch

      def schedule_row(row)
        claimed = EventDeliveryWindow.transaction do
          row.lock!
          next false unless EventDeliveryWindow.recoverable_row?(row)

          row.update!(job_scheduled: true)
          true
        end
        perform(job_args(row), wait: 0) if claimed
      end
      private_class_method :schedule_row

      def perform(args, wait:)
        job = DeliverEventWebhookJob
        wait.to_i.positive? ? job.set(wait: wait).perform_later(**args) : job.perform_later(**args)
      end
      private_class_method :perform

      def job_args(row)
        {
          subscription_id: row.subscription_id,
          event_id: row.latest_event_id,
          recording_id: row.recording_id,
          actor_type: row.actor_type,
          actor_id: row.actor_id
        }.compact
      end
      private_class_method :job_args
    end
  end
end
