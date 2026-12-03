# frozen_string_literal: true

module RecordingStudioMcp
  module ToolDocs
    module_function

    def named_docs_tag_suffix(registration, api, type_name)
      return named_action_tag_suffix(registration, api, type_name) if registration.target.action?

      named_crud_tag_suffix(registration, api, type_name)
    end
    private_class_method :named_docs_tag_suffix

    def named_action_tag_suffix(registration, api, type_name)
      return unless registration.target.action?

      Documentation::Openapi::ActionDocs.tag_suffix(registration.target.value, api, type_name)
    end
    private_class_method :named_action_tag_suffix

    def named_crud_tag_suffix(registration, api, type_name)
      return unless registration.target.operation?

      crud_openapi_tag_suffix(type_registration(type_name, api)&.openapi, registration.target.value)
    end
    private_class_method :named_crud_tag_suffix

    def crud_openapi_tag_suffix(openapi, operation)
      return unless openapi.is_a?(Hash)

      entry = openapi[operation] || openapi[operation.to_s]
      return unless entry.is_a?(Hash)

      entry[:tag_suffix].presence || entry["tag_suffix"].presence
    end
    private_class_method :crud_openapi_tag_suffix
  end
end
