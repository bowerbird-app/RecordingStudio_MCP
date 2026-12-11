# frozen_string_literal: true

module RecordingStudioMcp
  module EventDelivery
    module TablePresence
      def table_available?
        return true if @table_present

        present = probe_table
        @table_present = true if present
        present
      end

      private

      def probe_table
        connection_pool.with_connection { |connection| connection.data_source_exists?(table_name) }
      rescue ActiveRecord::NoDatabaseError, ActiveRecord::StatementInvalid, ActiveRecord::ConnectionNotEstablished
        false
      end
    end
  end
end
