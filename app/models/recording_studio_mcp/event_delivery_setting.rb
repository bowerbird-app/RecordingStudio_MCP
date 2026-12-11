# frozen_string_literal: true

module RecordingStudioMcp
  class EventDeliverySetting < ApplicationRecord
    extend EventDelivery::TablePresence

    self.table_name = "recording_studio_mcp_event_delivery_settings"
    self.primary_key = "id"

    KEY = "default"
    CACHE_TTL = 1.0

    after_commit { self.class.reset_cache! }
    after_rollback { self.class.reset_cache! }

    def self.reset_cache!
      @enabled_cache = nil
      @enabled_expires_at = nil
    end

    def self.deliveries_enabled?
      return true unless table_available?
      return @enabled_cache if cache_fresh?

      @enabled_cache = fetch_enabled
      @enabled_expires_at = monotonic_now + CACHE_TTL
      @enabled_cache
    end

    def self.disable!
      upsert_enabled(false)
    end

    def self.enable!
      upsert_enabled(true)
      EventDeliveryWindow.schedule_pending!
    end

    def self.fetch_enabled
      row = find_by(id: KEY)
      row.nil? || row.deliveries_enabled
    end
    private_class_method :fetch_enabled

    def self.cache_fresh?
      @enabled_expires_at && monotonic_now < @enabled_expires_at
    end
    private_class_method :cache_fresh?

    def self.monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
    private_class_method :monotonic_now

    def self.upsert_enabled(enabled)
      return unless table_available?

      row = find_or_initialize_by(id: KEY)
      row.deliveries_enabled = enabled
      row.save!
      reset_cache!
    end
    private_class_method :upsert_enabled
  end
end
