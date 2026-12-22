# frozen_string_literal: true

module RecordingStudioMcp
  module Api
    module Operations
      class FailedCalls
        def self.call(context)
          Operations.authorize!(context)
          params = context.params
          since = Operations.parse_since(Operations.param(params, :since))
          relation = filter(Operations.failed_logs.where(occurred_at: since..), params)
          limit = Operations.bounded_limit(Operations.param(params, :limit))
          { limit: limit, calls: relation.order(occurred_at: :desc).limit(limit).map { |log| call_row(log) } }
        end

        def self.filter(relation, params)
          {
            subject_name: Operations.param(params, :tool),
            method_name: Operations.param(params, :method_name),
            api_key: Operations.param(params, :api_key),
            error_code: Operations.param(params, :error_code)
          }.each do |column, value|
            value = value.to_s.presence
            relation = relation.where(column => value) if value
          end
          relation
        end

        def self.call_row(log)
          row = log.slice(
            :method_name, :subject_name, :status_code, :duration_ms,
            :error_code, :error_class, :api_key, :api_client_id
          ).symbolize_keys
          row.merge(
            occurred_at: log.occurred_at&.iso8601,
            error_message: UsageScrub.message(log.error_message)
          )
        end
      end
    end
  end
end
