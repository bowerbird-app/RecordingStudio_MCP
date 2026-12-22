# frozen_string_literal: true

module RecordingStudioMcp
  module Api
    module Operations
      class FailingSubscriptions
        def self.call(context)
          Operations.authorize!(context)
          limit = Operations.bounded_limit(Operations.param(context.params, :limit))
          { subscriptions: rows(limit).map { |row| subscription_row(row) } }
        end

        def self.rows(limit)
          return [] unless EventSubscription.table_available?

          EventSubscription.expire_past_ttl!
          EventSubscription.where("failure_count > 0")
                           .where(status: [EventSubscription::ACTIVE, EventSubscription::INACTIVE])
                           .order(failure_count: :desc, updated_at: :desc)
                           .limit(limit)
        end

        def self.subscription_row(row)
          {
            id: row.id,
            event_name: row.event_name,
            status: row.status,
            failure_count: row.failure_count,
            last_delivered_at: row.last_delivered_at&.iso8601,
            last_error: UsageScrub.message(row.last_error)
          }
        end
      end
    end
  end
end
