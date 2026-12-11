# frozen_string_literal: true

module RecordingStudioMcp
  class EventDeliverySetting < ApplicationRecord
    self.table_name = "recording_studio_mcp_event_delivery_settings"
    self.primary_key = "id"

    KEY = "default"

    def self.table_available?
      connection_pool.with_connection { |connection| connection.data_source_exists?(table_name) }
    rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
      false
    end

    def self.deliveries_enabled?
      return true unless table_available?

      row = find_by(id: KEY)
      row.nil? || row.deliveries_enabled
    end

    def self.disable!
      upsert_enabled(false)
    end

    def self.enable!
      upsert_enabled(true)
      EventDeliveryWindow.schedule_pending!
    end

    def self.upsert_enabled(enabled)
      return unless table_available?

      row = find_or_initialize_by(id: KEY)
      row.deliveries_enabled = enabled
      row.save!
    end
    private_class_method :upsert_enabled
  end
end
