# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    class Claim
      STALE = ((CallbackHttp::TIMEOUT * 3) + CallbackHttp::TIMEOUT).seconds

      def initialize(row)
        @row = row
      end

      def live?
        @row.claim_token.present? && !stale?
      end

      def pending?
        @row.event_count.to_i.positive? && !live?
      end

      def stale?
        @row.claimed_at.present? && @row.claimed_at < STALE.ago
      end

      def take
        return :empty unless pending?
        return :paused unless EventDeliverySetting.deliveries_enabled?

        wait = RateCap.new(@row).wait
        if wait&.positive?
          keep_scheduled!
          return [:defer, wait]
        end

        apply!
        @row
      end

      def apply!
        @row.claim_token = SecureRandom.uuid
        @row.claimed_at = Time.current
        @row.snapshot_count = @row.event_count.to_i
        @row.snapshot_latest_event_id = @row.latest_event_id
        @row.snapshot_event_ids = Array(@row.event_ids)
        @row.save!
      end

      def release!
        return if @row.claim_token.blank?

        @row.update!(claim_token: nil, claimed_at: nil)
      end

      def mark_posted!
        extra = 0
        locked { extra = finish_post! }
        extra
      end

      private

      def keep_scheduled!
        return if @row.job_scheduled

        @row.job_scheduled = true
        @row.save!
      end

      def locked(&block)
        if @row.respond_to?(:with_lock)
          @row.with_lock(&block)
        else
          block.call
        end
      end

      def finish_post!
        extra = @row.event_count.to_i - @row.snapshot_count.to_i
        @row.claim_token = nil
        @row.claimed_at = nil
        RateCap.new(@row).bump!
        keep_extra(extra)
        @row.job_scheduled = extra.positive?
        @row.save!
        extra
      end

      def keep_extra(extra)
        if extra.positive?
          @row.event_count = extra
          @row.event_ids = Array(@row.event_ids).last(extra.clamp(0, EventDeliveryWindow::MAX_EVENT_IDS))
        else
          @row.event_count = 0
          @row.event_ids = []
        end
      end
    end
  end
end
