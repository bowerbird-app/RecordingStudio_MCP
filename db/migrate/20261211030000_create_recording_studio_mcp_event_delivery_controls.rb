# frozen_string_literal: true

class CreateRecordingStudioMcpEventDeliveryControls < ActiveRecord::Migration[8.1]
  def change
    create_table :recording_studio_mcp_event_delivery_settings, id: :string do |t|
      t.boolean :deliveries_enabled, null: false, default: true

      t.timestamps
    end

    create_table :recording_studio_mcp_event_delivery_windows, id: false do |t|
      t.string :subscription_id, null: false, primary_key: true
      t.integer :event_count, null: false, default: 0
      t.jsonb :event_ids, null: false, default: []
      t.string :latest_event_id
      t.string :recording_id
      t.string :actor_type
      t.string :actor_id
      t.boolean :job_scheduled, null: false, default: false
      t.string :claim_token
      t.datetime :claimed_at
      t.integer :snapshot_count, null: false, default: 0
      t.string :snapshot_latest_event_id
      t.jsonb :snapshot_event_ids, null: false, default: []
      t.datetime :rate_period_started_at
      t.integer :rate_delivery_count, null: false, default: 0

      t.timestamps
    end

    add_index :recording_studio_mcp_event_delivery_windows, :job_scheduled,
              where: "job_scheduled = FALSE AND event_count > 0",
              name: "index_rs_mcp_event_windows_on_pending"
  end
end
