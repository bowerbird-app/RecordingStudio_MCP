# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    module WindowStore
      def unschedule(subscription_id)
        return unless table_available?

        where(subscription_id: subscription_id).update_all(job_scheduled: false, updated_at: Time.current)
      end

      def discard_pending(subscription_id)
        return unless table_available?

        where(subscription_id: subscription_id).update_all(discard_attributes.merge(updated_at: Time.current))
      end

      def schedule_pending!
        Enqueue.recover_pending!
      end

      def recoverable
        where("event_count > 0")
          .where("(claim_token IS NULL OR claim_token = '' OR claimed_at < ?)", Claim::STALE.ago)
          .where("job_scheduled = FALSE OR updated_at < ?", recover_cutoff)
      end

      def recoverable_row?(row)
        return false if row.event_count.to_i.zero?
        return false if Claim.new(row).live?
        return true unless row.job_scheduled

        row.updated_at < recover_cutoff
      end

      private

      def discard_attributes
        {
          event_count: 0,
          event_ids: [],
          claim_token: nil,
          claimed_at: nil,
          job_scheduled: false,
          snapshot_count: 0,
          snapshot_latest_event_id: nil,
          snapshot_event_ids: []
        }
      end

      def recover_cutoff
        [coalesce_wait, 1].max.seconds.ago
      end
    end
  end
end
