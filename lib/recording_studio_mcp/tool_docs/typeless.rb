# frozen_string_literal: true

module RecordingStudioMcp
  module ToolDocs
    OpenapiTagSource = Data.define(:openapi, :name)
    private_constant :OpenapiTagSource

    module_function

    def typeless_named_tree_tags(registration, api)
      action = typeless_capability_action(registration, api)
      return tree_tags unless action

      typeless_openapi_sources(action, api).filter_map { |source| tags_from_openapi(source, api) }.first ||
        tree_tags
    end
    private_class_method :typeless_named_tree_tags

    def typeless_capability_action(registration, api)
      return unless registration&.target&.action?

      RecordingStudioApi.capability_action(registration.target.value, api: api)
    end
    private_class_method :typeless_capability_action

    def typeless_openapi_sources(action, api)
      types = Catalog.new(api: api).type_names_for_action(action.name)
      overlays = types.map do |type_name|
        OpenapiTagSource.new(action.openapi_for(type: type_name, action: action.name), action.name)
      end
      overlays + [action]
    end
    private_class_method :typeless_openapi_sources

    def tags_from_openapi(source, api)
      listed_tags(source).presence || endpoint_group_names(source, api).presence
    end
    private_class_method :tags_from_openapi
  end
end
