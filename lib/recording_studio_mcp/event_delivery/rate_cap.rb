# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    class RateCap
      def initialize(row)
        @row = row
      end

      def wait
        limit = RecordingStudioMcp.configuration.event_deliveries_per_subscription.to_i
        return if limit <= 0

        started = @row.rate_period_started_at
        now = Time.current
        return if started.blank? || started <= now - period
        return if @row.rate_delivery_count.to_i < limit

        remaining = (started + period) - now
        remaining.positive? ? remaining : nil
      end

      def bump!
        now = Time.current
        if @row.rate_period_started_at.blank? || @row.rate_period_started_at <= now - period
          @row.rate_period_started_at = now
          @row.rate_delivery_count = 1
        else
          @row.rate_delivery_count = @row.rate_delivery_count.to_i + 1
        end
      end

      private

      def period
        RecordingStudioMcp.configuration.event_delivery_period
      end
    end
  end
end
