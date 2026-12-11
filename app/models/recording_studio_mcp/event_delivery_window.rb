# frozen_string_literal: true

module RecordingStudioMcp
  class EventDeliveryWindow < ApplicationRecord
    extend EventDelivery::TablePresence
    extend EventDelivery::WindowStore

    self.table_name = "recording_studio_mcp_event_delivery_windows"
    self.primary_key = "subscription_id"

    MAX_EVENT_IDS = 20

    def self.coalesce_wait
      value = RecordingStudioMcp.configuration.event_coalesce_window
      value.respond_to?(:to_i) ? value.to_i : 0
    end

    def self.absorb(**args)
      return :immediate unless table_available?

      transaction { absorb_locked(**args) }
    end

    def self.take_for_job(subscription_id)
      return :legacy unless table_available?

      transaction do
        row = lock.find_by(subscription_id: subscription_id)
        return :legacy if row.nil?

        EventDelivery::Claim.new(row).take
      end
    end

    def record_event!(event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      self.latest_event_id = event_id
      self.event_count = event_count.to_i + 1
      self.event_ids = next_event_ids(event_id)
      assign_context(recording_id, actor_type, actor_id)
      save!
    end

    private

    def next_event_ids(event_id)
      (Array(event_ids).map(&:to_s) + [event_id.to_s]).last(MAX_EVENT_IDS)
    end

    def assign_context(recording_id, actor_type, actor_id)
      self.recording_id = recording_id if recording_id.present?
      self.actor_type = actor_type if actor_type.present?
      self.actor_id = actor_id if actor_id.present?
    end

    def self.absorb_locked(subscription_id:, event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      row = locked_row(subscription_id)
      stale = recoverable_row?(row)
      row.record_event!(
        event_id: event_id,
        recording_id: recording_id,
        actor_type: actor_type,
        actor_id: actor_id
      )
      decide_schedule(row, stale: stale)
    end
    private_class_method :absorb_locked

    def self.decide_schedule(row, stale: false)
      return :paused unless EventDeliverySetting.deliveries_enabled?
      return :pending if row.job_scheduled && !stale

      row.update!(job_scheduled: true)
      :schedule
    end
    private_class_method :decide_schedule

    def self.locked_row(subscription_id)
      loop do
        row = lock.find_by(subscription_id: subscription_id)
        return row if row

        create_empty!(subscription_id)
      rescue ActiveRecord::RecordNotUnique
        next
      end
    end
    private_class_method :locked_row

    def self.create_empty!(subscription_id)
      create!(
        subscription_id: subscription_id,
        event_count: 0,
        event_ids: [],
        snapshot_event_ids: [],
        job_scheduled: false,
        rate_delivery_count: 0
      )
    end
    private_class_method :create_empty!
  end
end
