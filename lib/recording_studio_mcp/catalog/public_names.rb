# frozen_string_literal: true

module RecordingStudioMcp
  class Catalog
    module PublicNames
      def displayed_type_name(type)
        displayed_type_names.fetch(type.to_s, type.to_s)
      end

      def displayed_type_names
        @displayed_type_names ||= build_displayed_type_names.freeze
      end

      private

      def build_displayed_type_names
        registered_types.index_with { |type| public_name_for(type) }
      end

      def type_name_matches(name)
        registered_types.select { |type| public_name_for(type) == name }
      end

      def public_name_for(type)
        name = type.to_s
        recordable = registration_for(name)
        return recordable.public_name if recordable

        mcp_type = RecordingStudioMcp.configuration.type(name)
        mcp_type&.type.presence || name
      end
    end
  end
end
