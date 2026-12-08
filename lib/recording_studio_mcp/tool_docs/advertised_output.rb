# frozen_string_literal: true

module RecordingStudioMcp
  module ToolDocs
    module AdvertisedOutput
      OBJECT_TYPE = "object"
      STRUCTURAL_KEYS = %w[properties items oneOf anyOf allOf $ref patternProperties].freeze

      module_function

      def schema(declared, output)
        text = output.to_s.strip
        if text.present?
          return described_object(declared, text) if missing?(declared) || bare_object?(declared)

          return declared
        end

        missing?(declared) ? nil : declared
      end

      def declared(lookup:, endpoint: nil)
        from_lookup = lookup&.output_schema
        from_endpoint = Endpoint.output_schema(endpoint) if endpoint
        return from_endpoint if real_schema?(from_endpoint)
        return from_lookup if real_schema?(from_lookup)
        return from_endpoint if endpoint

        from_lookup
      end

      def missing?(schema)
        schema.nil? || (schema.respond_to?(:empty?) && schema.empty?)
      end

      def bare_object?(schema)
        schema.is_a?(Hash) && object_type?(schema) && !real_schema?(schema)
      end

      def real_schema?(schema)
        return false unless schema.is_a?(Hash)

        STRUCTURAL_KEYS.any? { |key| schema.key?(key) || schema.key?(key.to_sym) }
      end

      def object_type?(schema)
        type = schema[:type] || schema["type"]
        type.to_s == OBJECT_TYPE
      end

      def described_object(declared, text)
        base = missing?(declared) ? { type: OBJECT_TYPE } : declared.dup
        write(base, :type, OBJECT_TYPE) unless object_type?(base)
        write(base, :description, text)
        base
      end
      private_class_method :described_object

      def write(hash, key, value)
        if hash.key?(key.to_s) && !hash.key?(key)
          hash[key.to_s] = value
        else
          hash[key] = value
        end
      end
      private_class_method :write
    end
  end
end
