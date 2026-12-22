# frozen_string_literal: true

module RecordingStudioMcp
  module Api
    module Operations
      class ErrorSummary
        def self.call(context)
          Operations.authorize!(context)
          hours = Operations.hours_window(Operations.param(context.params, :hours))
          api_key = Operations.param(context.params, :api_key).to_s.presence
          { hours: hours, api_key: api_key, groups: grouped_rows(hours, api_key) }
        end

        def self.grouped_rows(hours, api_key)
          rows = grouped_pluck(failed_relation(hours, api_key))
          rows.map { |row| summary_row(row) }.sort_by { |row| [-row.fetch(:count), row.fetch(:tool).to_s] }
        end

        def self.failed_relation(hours, api_key)
          relation = Operations.failed_logs.where(occurred_at: hours.hours.ago..)
          api_key ? relation.where(api_key: api_key) : relation
        end

        def self.grouped_pluck(relation)
          relation.group(:subject_name, :error_code, :error_class)
                  .pluck(
                    :subject_name,
                    :error_code,
                    :error_class,
                    Arel.sql("COUNT(*)"),
                    Arel.sql("MAX(occurred_at)")
                  )
        end

        def self.summary_row(row)
          tool, error_code, error_class, count, latest = row
          {
            tool: tool.to_s,
            error_code: error_code,
            error_class: error_class,
            count: count.to_i,
            latest_occurred_at: latest&.iso8601
          }
        end
      end
    end
  end
end
