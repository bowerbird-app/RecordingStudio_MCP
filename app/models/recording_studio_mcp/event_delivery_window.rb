# frozen_string_literal: true

module RecordingStudioMcp
  class EventDeliveryWindow < ApplicationRecord
    self.table_name = "recording_studio_mcp_event_delivery_windows"
    self.primary_key = "subscription_id"

    MAX_EVENT_IDS = 20
    STALE_CLAIM = 30.seconds
    PAUSED = :paused
    EMPTY = :empty
    LEGACY = :legacy

    def self.table_available?
      connection_pool.with_connection { |connection| connection.data_source_exists?(table_name) }
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
      false
    end

    def self.coalesce_wait
      duration_seconds(RecordingStudioMcp.configuration.event_coalesce_window)
    end

    def self.absorb(subscription_id:, event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      return :immediate unless table_available?

      transaction do
        row = locked_row(subscription_id)
        row.record_event!(
          event_id: event_id,
          recording_id: recording_id,
          actor_type: actor_type,
          actor_id: actor_id
        )
        return :pending if row.job_scheduled
        return PAUSED unless EventDeliverySetting.deliveries_enabled?

        row.update!(job_scheduled: true)
        :schedule
      end
    end

    def self.take_for_job(subscription_id)
      return LEGACY unless table_available?

      transaction do
        row = lock.find_by(subscription_id: subscription_id)
        return LEGACY if row.nil?
        return EMPTY unless row.pending?
        return PAUSED unless EventDeliverySetting.deliveries_enabled?

        wait = row.rate_wait
        return [:defer, wait] if wait&.positive?

        row.claim!
        row
      end
    end

    def self.unschedule(subscription_id)
      return unless table_available?

      where(subscription_id: subscription_id).update_all(job_scheduled: false, updated_at: Time.current)
    end

    def self.discard_pending(subscription_id)
      return unless table_available?

      where(subscription_id: subscription_id).update_all(
        event_count: 0,
        event_ids: [],
        claim_token: nil,
        claimed_at: nil,
        job_scheduled: false,
        snapshot_count: 0,
        snapshot_latest_event_id: nil,
        snapshot_event_ids: [],
        updated_at: Time.current
      )
    end

    def self.schedule_pending!
      return unless table_available?
      return unless EventDeliverySetting.deliveries_enabled?

      where(job_scheduled: false).where("event_count > 0").find_each do |row|
        scheduled = transaction do
          row.lock!
          next false if row.job_scheduled || row.event_count.to_i.zero?

          row.update!(job_scheduled: true)
          true
        end
        next unless scheduled

        enqueue_follow_up(row)
      end
    end

    def self.enqueue_follow_up(row)
      wait = coalesce_wait
      args = {
        subscription_id: row.subscription_id,
        event_id: row.latest_event_id,
        recording_id: row.recording_id,
        actor_type: row.actor_type,
        actor_id: row.actor_id
      }.compact
      job = DeliverEventWebhookJob
      wait.positive? ? job.set(wait: wait).perform_later(**args) : job.perform_later(**args)
    end

    def self.duration_seconds(value)
      return 0 if value.nil?
      return value.to_i if value.respond_to?(:to_i)

      0
    end
    private_class_method :duration_seconds

    def self.locked_row(subscription_id)
      loop do
        row = lock.find_by(subscription_id: subscription_id)
        return row if row

        create!(
          subscription_id: subscription_id,
          event_count: 0,
          event_ids: [],
          snapshot_event_ids: [],
          job_scheduled: false,
          rate_delivery_count: 0
        )
      rescue ActiveRecord::RecordNotUnique
        next
      end
    end
    private_class_method :locked_row

    def pending?
      event_count.to_i.positive? && (claim_token.blank? || stale_claim?)
    end

    def record_event!(event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      self.latest_event_id = event_id
      self.event_count = event_count.to_i + 1
      ids = Array(event_ids).map(&:to_s)
      ids << event_id.to_s
      self.event_ids = ids.last(MAX_EVENT_IDS)
      self.recording_id = recording_id if recording_id.present?
      self.actor_type = actor_type if actor_type.present?
      self.actor_id = actor_id if actor_id.present?
      save!
    end

    def claim!
      self.claim_token = SecureRandom.uuid
      self.claimed_at = Time.current
      self.snapshot_count = event_count.to_i
      self.snapshot_latest_event_id = latest_event_id
      self.snapshot_event_ids = Array(event_ids)
      save!
    end

    def mark_posted!
      extra = event_count.to_i - snapshot_count.to_i
      self.claim_token = nil
      self.claimed_at = nil
      bump_rate!
      if extra.positive?
        self.event_count = extra
        self.event_ids = Array(event_ids).last(extra.clamp(0, MAX_EVENT_IDS))
      else
        self.event_count = 0
        self.event_ids = []
      end
      self.job_scheduled = false
      save!
      extra
    end

    def release_claim!
      return if claim_token.blank?

      update!(claim_token: nil, claimed_at: nil)
    end

    def rate_wait
      limit = RecordingStudioMcp.configuration.event_deliveries_per_subscription.to_i
      return if limit <= 0

      period = RecordingStudioMcp.configuration.event_delivery_period
      started = rate_period_started_at
      now = Time.current
      return if started.blank? || started <= now - period
      return if rate_delivery_count.to_i < limit

      wait = (started + period) - now
      wait.positive? ? wait : nil
    end

    def bump_rate!
      now = Time.current
      period = RecordingStudioMcp.configuration.event_delivery_period
      if rate_period_started_at.blank? || rate_period_started_at <= now - period
        self.rate_period_started_at = now
        self.rate_delivery_count = 1
      else
        self.rate_delivery_count = rate_delivery_count.to_i + 1
      end
    end

    def stale_claim?
      claimed_at.present? && claimed_at < STALE_CLAIM.ago
    end
  end
end
