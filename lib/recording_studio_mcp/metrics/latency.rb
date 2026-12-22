# frozen_string_literal: true

module RecordingStudioMcp
  module Metrics
    module Latency
      WINDOW = 24.hours

      module_function

      def rows
        return [] unless UsageLog.table_available?

        grouped = tool_calls.group(:subject_name)
        maxima = grouped.maximum(:duration_ms)
        ranked_rows(percentile_rows(grouped), maxima)
      end

      def tool_calls
        UsageLog.where(method_name: "tools/call")
                .where(occurred_at: WINDOW.ago..)
                .where.not(subject_name: "")
      end

      def percentile_rows(grouped)
        grouped.pluck(:subject_name, Arel.sql("percentile_cont(0.95) WITHIN GROUP (ORDER BY duration_ms)"))
      end

      def ranked_rows(p95, maxima)
        rows = p95.map { |tool, value| latency_row(tool, value, maxima) }
        rows.sort_by { |row| [-row.fetch(:p95), row.fetch(:key)] }
      end

      def latency_row(tool, value, maxima)
        rounded = value.to_f.round
        {
          key: tool.to_s,
          value: rounded,
          p95: rounded,
          max: maxima[tool].to_i
        }
      end
    end
  end
end
