# frozen_string_literal: true

module RecordingStudioMcp
  module Tools
    TREE_NAMES = %w[list show create update delete capability_action describe].freeze
    TREE_OPERATION_TOOLS = {
      index: "list",
      show: "show",
      create: "create",
      update: "update",
      destroy: "delete"
    }.freeze
    FIELD_META_KEYS = %w[name required type allowed_values description immutable_on_update].freeze
    PARENT_ID_DESCRIPTION = "Parent recording id. The type says which record this one goes in."
    CREATE_IDEMPOTENCY_KEY = "Create idempotency key. Same as the API Idempotency-Key header."
    READ_HTTP_VERBS = %i[get head].freeze
    PURE_CREATE_NAME = /(?:\A|_)(?:create|add)(?:\z|_)/

    module_function

    def definitions(access_grant: nil, api: nil)
      ToolSurface.for(access_grant: access_grant, api: api).tool_definitions
    end

    def advertised_tree_names(catalog)
      operations = Array(catalog.visible_operations).map(&:to_sym)
      names = TREE_OPERATION_TOOLS.filter_map do |operation, name|
        name if operations.include?(operation)
      end
      names << "capability_action" if catalog.capability_actions?
      names << "describe"
      names
    end

    def tree_definitions(catalog)
      advertised_tree_names(catalog).map { |name| public_send("#{name}_tool", catalog) }
    end

    def endpoint_tool(endpoint, api: nil, copy: {}, **options)
      ToolDocs.decorate(
        tool(endpoint_tool_options(endpoint, api, copy: copy, **options.slice(:destructive, :open_world))),
        output_schema: advertised_output_schema(
          lookup: options[:lookup], endpoint: endpoint, output: options[:output]
        )
      )
    end

    def metric_tool(built, metric = built.metric)
      ToolDocs.decorate(
        tool(metric_tool_options(built, metric)),
        output_schema: ToolDocs.metric_output_schema
      )
    end

    def metric_tool_options(built, metric)
      metric.definition_options.merge(title: built.title, description: built.description)
    end

    def endpoint_tool_options(endpoint, api, copy: {}, destructive: nil, open_world: nil)
      schema = FileParams.apply(EndpointSchema.build(endpoint, copy: copy), endpoint)
      read_only = read_http_verb?(endpoint.http_verb)
      options = {
        name: endpoint.name,
        title: endpoint_title(endpoint),
        description: endpoint_description(endpoint),
        read_only: read_only,
        destructive: endpoint_destructive?(endpoint, destructive),
        open_world: open_world_hint(read_only, open_world),
        idempotent: read_only,
        required: schema.fetch(:required),
        properties: schema.fetch(:properties)
      }
      options[:additional_properties] = schema[:additionalProperties] if schema.key?(:additionalProperties)
      options.merge(api: api)
    end

    def list_tool(catalog)
      ToolDocs.decorate(
        tool(
          name: "list",
          title: "List records",
          description: list_description(catalog),
          read_only: true,
          idempotent: true,
          required: ["type"],
          properties: list_properties(catalog)
        ),
        output_schema: ToolDocs.list_output_schema(catalog)
      )
    end

    def list_description(catalog)
      extra = if catalog.list_parent_id?
                "Pass parent_id to list children of that parent. It only filters for the listed types. "
              else
                ""
              end
      "List records of one type on this OauthClient's named API. #{extra}" \
        "Call describe if you do not know the type. " \
        "Send pagination_token from meta.next_pagination_token to get the next page. " \
        "Returns records and meta."
    end

    def list_properties(catalog)
      properties = {
        type: catalog.type_schema_for(:index),
        q: protocol_field(:string, "Search query across writable and sortable fields.", allow_blank: true),
        limit: protocol_field(:integer, "Page size."),
        sort: protocol_field(
          :string,
          "Sort by a sortable field. created_at is always allowed and is the default. " \
          "order sets the direction.",
          allow_blank: true
        ),
        order: protocol_field(:string, "asc or desc.", allow_blank: true),
        filter: protocol_field(:object, "Attribute filters allowed by the named API."),
        pagination_token: protocol_field(
          :string,
          "Pass meta.next_pagination_token from the previous list result to fetch the next page.",
          allow_blank: true
        )
      }
      return properties unless catalog.list_parent_id?

      {
        type: properties[:type],
        parent_id: protocol_field(
          :string,
          "Parent recording id. Only filters for the listed types. " \
          "root_id on a record is the workspace, not this parent.",
          allow_blank: true
        )
      }.merge(properties.except(:type))
    end

    def show_tool(catalog)
      ToolDocs.decorate(
        tool(
          name: "show",
          title: "Show a record",
          description: show_description(catalog),
          read_only: true,
          idempotent: true,
          required: %w[type id],
          properties: {
            type: catalog.type_schema_for(:show),
            id: protocol_field(:string, "Recording id.")
          }
        ),
        output_schema: ToolDocs.record_output_schema(catalog)
      )
    end

    def create_tool(catalog)
      built = ToolDocs.decorate(
        tool(
          name: "create",
          title: "Create a record",
          description: create_description(catalog),
          read_only: false,
          destructive: false,
          idempotent: true,
          additional_properties: true,
          required: ["type"],
          properties: create_properties(catalog)
        ),
        output_schema: ToolDocs.record_output_schema(catalog)
      )
      requirements = create_type_requirements(catalog)
      built[:inputSchema][:allOf] = requirements if requirements.any?
      built
    end

    def create_type_requirements(catalog)
      catalog.type_names_for(:create).filter_map do |type_name|
        lookup_clause(catalog, type_name, :create)
      end
    end

    def lookup_clause(catalog, type_name, operation)
      lookup = RecordingStudioApi.lookup(api: catalog.api, recordable_type: type_name, operation: operation)
      contract = SchemaFromContract.contract_for(lookup, type: type_name)
      return if contract.blank?

      properties, required = lookup_clause_fields(catalog, lookup, type_name, operation, contract)
      clause = {
        if: {
          properties: { type: { const: catalog.displayed_type_name(type_name) } },
          required: ["type"]
        },
        then: { properties: properties }
      }
      clause[:then][:required] = required if required.any?
      clause
    end

    def lookup_clause_fields(catalog, lookup, type_name, operation, contract)
      properties = SchemaFromContract.properties_for(
        lookup,
        recordable_type: type_name,
        operation: operation,
        api: catalog.api
      )
      required = SchemaFromContract.required_names(contract)
      return [properties, required] unless operation == :create
      return without_parent_id(properties, required) if server_parent_type?(catalog, type_name)
      return [properties, required] unless catalog.parent_required?(type_name)

      parent_fields(catalog, type_name, properties, required)
    end

    def create_description(catalog)
      parent = caller_supplies_parent?(catalog) ? "Child types need parent_id. " : ""
      "Changes data by creating a record. Send writable fields at the root, " \
        "for example title, not nested under attributes. " \
        "#{parent}Call describe for included tools and relationships. " \
        "Returns the created record."
    end

    def create_properties(catalog)
      type_field = catalog.type_schema_for(:create)
      idempotency_key = protocol_field(:string, CREATE_IDEMPOTENCY_KEY, allow_blank: true)
      return { type: type_field, idempotency_key: idempotency_key } unless caller_supplies_parent?(catalog)

      {
        type: type_field,
        parent_id: protocol_field(:string, PARENT_ID_DESCRIPTION, required: false, allow_blank: true),
        idempotency_key: idempotency_key
      }
    end

    def caller_supplies_parent?(catalog)
      return true unless catalog.respond_to?(:caller_supplies_create_parent?)

      catalog.caller_supplies_create_parent?
    end

    def server_parent_type?(catalog, type_name)
      catalog.respond_to?(:server_chosen_create_parent?) && catalog.server_chosen_create_parent?(type_name)
    end

    def without_parent_id(properties, required)
      [properties.except(:parent_id), required - ["parent_id"]]
    end

    def parent_fields(catalog, type_name, properties, required)
      optional = catalog.workspace_parent_id(type_name).present?
      merged = properties.merge(parent_id: parent_id_schema(catalog, type_name))
      next_required = optional ? (required - ["parent_id"]) : (required | ["parent_id"])
      [merged, next_required]
    end

    def update_tool(catalog)
      built = ToolDocs.decorate(
        tool(
          name: "update",
          title: "Update a record",
          description: "Changes data by updating a record. Send writable fields at the root, " \
                       "for example title, not nested under attributes. " \
                       "Call describe for the type. Returns the updated record.",
          read_only: false,
          destructive: true,
          idempotent: false,
          additional_properties: true,
          required: %w[type id],
          properties: {
            type: catalog.type_schema_for(:update),
            id: protocol_field(:string, "Recording id.")
          }
        ),
        output_schema: ToolDocs.record_output_schema(catalog)
      )
      requirements = update_type_requirements(catalog)
      built[:inputSchema][:allOf] = requirements if requirements.any?
      built
    end

    def update_type_requirements(catalog)
      catalog.type_names_for(:update).filter_map do |type_name|
        lookup_clause(catalog, type_name, :update)
      end
    end

    def delete_tool(catalog)
      ToolDocs.decorate(
        tool(
          name: "delete",
          title: "Delete a record",
          description: "May destructively change data by running the named API destroy operation. " \
                       "Call describe to see which types allow destroy. Returns the delete result.",
          read_only: false,
          destructive: true,
          idempotent: false,
          required: %w[type id],
          properties: {
            type: catalog.destroy_type_schema,
            id: protocol_field(:string, "Recording id.")
          }
        ),
        output_schema: ToolDocs.delete_output_schema
      )
    end

    def capability_action_tool(catalog)
      ToolDocs.decorate(
        tool(
          name: "capability_action",
          title: "Run a capability action",
          description: "May destructively change data by running one named API capability action on a record. " \
                       "Call describe for the type to see which actions are enabled. " \
                       "Root fields override params when both set the same key. " \
                       "Returns the action result.",
          read_only: false,
          destructive: true,
          idempotent: false,
          additional_properties: false,
          required: %w[type id action],
          properties: {
            type: catalog.type_schema,
            id: protocol_field(:string, "Recording id."),
            action: protocol_field(:string, "Enabled capability action name for this type."),
            idempotency_key: protocol_field(
              :string,
              Catalog::Reader::CAPABILITY_IDEMPOTENCY_KEY,
              allow_blank: true
            ),
            params: protocol_field(:object, "Action input as the named API expects it.")
          }
        ),
        output_schema: ToolDocs.action_output_schema
      )
    end

    def registered_tool(built, catalog)
      ToolDocs.decorate(
        tool(registered_tool_options(built, catalog)),
        output_schema: advertised_output_schema(lookup: built.lookup, output: built.registration&.output)
      )
    end

    def advertised_output_schema(lookup:, output:, endpoint: nil)
      ToolDocs::AdvertisedOutput.schema(
        ToolDocs::AdvertisedOutput.declared(lookup: lookup, endpoint: endpoint),
        output
      )
    end
    private_class_method :advertised_output_schema

    def registered_tool_options(built, catalog)
      registration = built.registration
      properties, required = named_schema_fields(built, catalog, registration)
      read_only = read_only_target?(registration, api: catalog.api)
      options = {
        name: registration.name,
        title: built.title,
        description: advertised_description(built, catalog, registration),
        read_only: read_only,
        destructive: destructive_target?(registration),
        open_world: open_world_hint(read_only, registration.open_world),
        idempotent: read_only || idempotency_advertised?(catalog, registration),
        required: required,
        properties: properties,
        api: catalog.api,
        registration: registration
      }
      options[:additional_properties] = false if registration.target.action?
      options
    end

    def named_schema_fields(built, catalog, registration)
      dropped = forced_keys(registration, built.lookup)
      properties = drop_forced_keys(lookup_properties(built, catalog, registration), dropped)
      required = SchemaFromContract.required_names(
        SchemaFromContract.contract_for(built.lookup, type: registration.type)
      ) - dropped
      properties, required = apply_named_protocol_fields(catalog, registration, properties, required)
      properties, required = apply_named_create_parent_id(catalog, registration, properties, required)
      properties, required = omit_named_server_action_parent(catalog, registration, properties, required)
      apply_named_idempotency_key(catalog, registration, properties, required)
    end

    def lookup_properties(built, catalog, registration)
      SchemaFromContract.properties_for(
        built.lookup,
        recordable_type: registration.type,
        operation: registration.target.value,
        api: catalog.api,
        copy: registration.input
      )
    end

    def forced_keys(registration, lookup = nil)
      keys = []
      keys << "action" if registration.target.action?
      keys << "type" if registration.type.present? && !keep_contract_type?(registration, lookup)
      keys
    end

    def keep_contract_type?(registration, lookup)
      registration.target.action? &&
        SchemaFromContract.contract_for(lookup, type: registration.type).key?("type")
    end

    def drop_forced_keys(properties, dropped)
      properties.except(*dropped.map(&:to_sym))
    end

    def apply_named_protocol_fields(catalog, registration, properties, required)
      properties, required = apply_named_typeless_type(catalog, registration, properties, required)
      properties, required = apply_named_member_id(catalog, registration, properties, required)
      apply_named_index_fields(catalog, registration, properties, required)
    end

    def apply_named_typeless_type(catalog, registration, properties, required)
      return [properties, required] unless named_typeless_action?(registration)

      merge_protocol_defaults(
        properties,
        required,
        { type: catalog.type_schema_for_action(registration.target.value) },
        extra_required: ["type"]
      )
    end

    def named_typeless_action?(registration)
      registration.target.action? && registration.type.blank?
    end

    def apply_named_member_id(catalog, registration, properties, required)
      return [properties, required] unless named_member_id?(registration)

      extra_required = optional_connected_root_access_id?(catalog, registration) ? [] : ["id"]
      merge_protocol_defaults(
        properties,
        required,
        { id: protocol_field(:string, "Recording id.") },
        extra_required: extra_required
      )
    end

    def optional_connected_root_access_id?(catalog, registration)
      return false unless registration.target.action?

      ConnectedRoot.optional_id?(catalog.access_grant, registration.type, registration.target.value)
    end

    def named_member_id?(registration)
      return true if registration.target.action?
      return false unless registration.target.operation?

      %i[show update destroy].include?(registration.target.value)
    end

    def apply_named_index_fields(catalog, registration, properties, required)
      return [properties, required] unless registration.target.operation? && registration.target.value == :index

      merge_protocol_defaults(properties, required, named_list_protocol_properties(catalog))
    end

    def named_list_protocol_properties(catalog)
      SchemaFromContract.overlay_copy(
        list_properties(catalog).except(:type),
        GenericTools::LIST.fetch(:input)
      )
    end

    def merge_protocol_defaults(properties, required, defaults, extra_required: [])
      merged = defaults.merge(properties) { |_key, protocol, property| prefer_protocol_enum(protocol, property) }
      [merged, (extra_required + required).uniq]
    end

    def prefer_protocol_enum(protocol, property)
      protocol_enum = enum_values(protocol)
      return property if protocol_enum.empty? || enum_values(property).any?
      return property unless property.is_a?(Hash)

      property.merge(enum: protocol_enum)
    end

    def enum_values(field)
      return [] unless field.is_a?(Hash)

      Array(field[:enum] || field["enum"])
    end

    def advertised_description(built, catalog, registration)
      text = built.description.to_s
      return text unless named_typeless_action?(registration)

      typeless_action_description(text, catalog, registration.target.value)
    end

    def typeless_action_description(text, catalog, action_name)
      enabled = catalog.displayed_names_for(catalog.type_names_for_action(action_name))
      list = enabled.any? ? enabled.join(", ") : "(none)"
      [text.to_s.strip.presence, "Enabled on #{list}."].compact.join(" ")
    end

    def apply_named_create_parent_id(catalog, registration, properties, required)
      return [properties, required] unless registration.target.operation? && registration.target.value == :create
      return [properties, required] if registration.type.blank?
      return without_parent_id(properties, required) if catalog.server_chosen_create_parent?(registration.type)
      return [properties, required] unless catalog.parent_required?(registration.type)

      parent_fields(catalog, registration.type, properties, required)
    end

    def omit_named_server_action_parent(catalog, registration, properties, required)
      return [properties, required] unless registration.target.action?
      return [properties, required] unless catalog.server_chosen_action_parent?(registration.target.value)

      without_parent_id(properties, required)
    end

    def apply_named_idempotency_key(catalog, registration, properties, required)
      return [properties, required] unless idempotency_advertised?(catalog, registration)

      field = protocol_field(:string, idempotency_description(registration), allow_blank: true)
      merge_protocol_defaults(properties, required, { idempotency_key: field })
    end

    def idempotency_advertised?(catalog, registration)
      return true if registration.target.operation? && registration.target.value == :create
      return false unless registration.target.action?

      catalog.action_creates?(registration.target.value, registration.type.presence)
    end

    def idempotency_description(registration)
      return CREATE_IDEMPOTENCY_KEY if registration.target.operation?

      Catalog::Reader::CAPABILITY_IDEMPOTENCY_KEY
    end

    def parent_id_schema(catalog, type_name)
      protocol_field(:string, parent_id_description(catalog, type_name), allow_blank: true)
    end

    def parent_id_description(catalog, type_name)
      child = catalog.displayed_type_name(type_name)
      parents = parent_type_names(catalog, type_name)
      lead = if parents.one?
               "Id of the #{parents.first} this #{child} goes in."
             elsif parents.any?
               "Id of the #{parents.to_sentence} this #{child} goes in."
             else
               "Parent recording id for this #{child}."
             end
      return lead unless workspace_parent_for?(catalog, type_name)

      "#{lead} A blank value then uses that workspace."
    end

    def parent_type_names(catalog, type_name)
      return [] unless catalog.respond_to?(:parent_rules_for)

      Array(catalog.parent_rules_for(type_name)["allowed_parent_types"]).map(&:to_s).reject(&:empty?)
    end

    def workspace_parent_for?(catalog, type_name)
      catalog.respond_to?(:workspace_parent_id) && catalog.workspace_parent_id(type_name).present?
    end

    def protocol_field(type, description, required: false, allow_blank: nil)
      blank = allow_blank.nil? ? type != :string : allow_blank
      SchemaFromContract.property(
        { type: type, required: required, allow_blank: blank },
        copy: { description: description }
      )
    end

    def read_only_target?(registration, api: nil)
      target = registration.target
      return %i[index show].include?(target.value) if target.operation?
      return false unless target.endpoint?

      read_http_verb?(endpoint_http_verb(target.value, api))
    end

    def endpoint_http_verb(name, api)
      return if api.blank?

      RecordingStudioApi.registered_endpoint(name, api: api)&.http_verb
    end

    def read_http_verb?(verb)
      READ_HTTP_VERBS.include?(verb.to_s.downcase.to_sym)
    end

    def destructive_target?(registration)
      return registration.destructive unless registration.destructive.nil?

      target = registration.target
      return operation_destructive?(target.value) if target.operation?
      return action_destructive?(registration) if target.action?

      false
    end

    def operation_destructive?(operation)
      %i[index show create].exclude?(operation.to_sym)
    end

    def action_destructive?(registration)
      !pure_create_name?(registration.name, registration.target.value)
    end

    def endpoint_destructive?(endpoint, explicit)
      return explicit unless explicit.nil?
      return false if read_http_verb?(endpoint.http_verb)
      return true if delete_http_verb?(endpoint.http_verb)

      !pure_create_name?(endpoint.name)
    end

    def delete_http_verb?(verb)
      verb.to_s.downcase.to_sym == :delete
    end

    def pure_create_name?(*names)
      names.any? { |name| name.to_s.match?(PURE_CREATE_NAME) }
    end

    def destructive_hint(options, read_only)
      return options[:destructive] unless options[:destructive].nil?
      return false if read_only

      !pure_create_name?(options[:name])
    end

    def open_world_hint(read_only, explicit)
      return explicit unless explicit.nil?

      !read_only
    end

    def hint_overrides(definition, registration)
      hints = registration_hint_overrides(registration)
      return definition if hints.empty?

      definition.merge(annotations: definition.fetch(:annotations).merge(hints))
    end

    def registration_hint_overrides(registration)
      return {} if registration.nil?

      hints = {}
      hints[:destructiveHint] = registration.destructive unless registration.destructive.nil?
      hints[:openWorldHint] = registration.open_world unless registration.open_world.nil?
      hints
    end

    def read_skill_tool(_catalog)
      ToolDocs.decorate(
        tool(
          name: Catalogs::READ_SKILL_NAME,
          title: "Read a skill",
          description: "Read one skill this connection can already see. Pass the name from describe. " \
                       "Returns the skill text.",
          read_only: true,
          idempotent: true,
          required: ["name"],
          properties: { name: protocol_field(:string, "Skill name from describe.") }
        ),
        output_schema: {
          type: "object",
          properties: { name: { type: "string" }, text: { type: "string" } },
          required: %w[name text],
          additionalProperties: false
        }
      )
    end

    def describe_tool(catalog)
      ToolDocs.decorate(
        tool(
          name: "describe",
          title: "Describe a type",
          description: describe_description(catalog),
          read_only: true,
          idempotent: true,
          required: ["type"],
          properties: { type: catalog.type_schema }
        ),
        output_schema: ToolDocs.describe_output_schema(catalog)
      )
    end

    def describe_description(catalog)
      returns = Instructions.describe_returns(catalog.capability_actions_advertised?)
      "Describe one type on this server. Returns #{returns}."
    end

    def show_description(catalog)
      sources = show_id_sources(catalog)
      return "Show one record by id. Returns the record." if sources.empty?

      "Show one record by id. Use #{sources} to get ids. Returns the record."
    end

    def show_id_sources(catalog)
      [
        ("list" if catalog.resolved_server&.tool?("list")),
        ("a create result" if catalog.resolved_server&.tool?("create"))
      ].compact.to_sentence(
        words_connector: " or ",
        two_words_connector: " or ",
        last_word_connector: " or "
      )
    end

    def endpoint_title(endpoint)
      endpoint.openapi[:summary].presence || endpoint.name.to_s.tr("_", " ").capitalize
    end

    def endpoint_description(endpoint)
      openapi = endpoint.openapi || {}
      openapi[:description].presence ||
        openapi[:summary].presence ||
        "#{endpoint_title(endpoint)}. #{endpoint.http_verb.to_s.upcase} #{endpoint.path}."
    end

    def tool(options)
      schema = {
        type: "object",
        properties: options.fetch(:properties),
        required: options.fetch(:required)
      }
      schema[:additionalProperties] = options[:additional_properties] if options.key?(:additional_properties)
      payload = {
        name: options.fetch(:name),
        title: options.fetch(:title),
        description: options.fetch(:description),
        inputSchema: schema
      }
      read_only = options.fetch(:read_only, false)
      payload[:annotations] = {
        readOnlyHint: read_only,
        destructiveHint: destructive_hint(options, read_only),
        idempotentHint: options.fetch(:idempotent, false),
        openWorldHint: open_world_hint(read_only, options[:open_world])
      }
      attach_meta(payload, options)
    end

    def attach_meta(payload, options)
      registration = options[:registration]
      crud = registration&.target&.operation?
      action = registration&.target&.action?
      attach_ui_meta(
        payload,
        crud || action ? registration.target.value : options[:name],
        options[:api],
        recordable_type: (registration.type if crud)
      )
      FileParams.annotate(payload)
      payload
    end

    def builtin_tool?(action_name)
      name = action_name.to_s
      TREE_NAMES.include?(name) || name == Catalogs::READ_SKILL_NAME
    end

    def attach_ui_meta(payload, action_name, api, recordable_type: nil)
      return if action_name.blank? || builtin_tool?(payload[:name])

      uri = McpUi.resource_uri_for(action_name: action_name, api: api, recordable_type: recordable_type)
      return if uri.blank?

      payload[:_meta] = (payload[:_meta] || {}).merge(ui: { resourceUri: uri })
    end

    private_class_method :tool, :endpoint_tool_options, :endpoint_title,
                         :endpoint_description, :list_description, :list_properties,
                         :create_type_requirements, :lookup_clause, :update_type_requirements,
                         :attach_meta, :attach_ui_meta, :builtin_tool?, :forced_keys, :keep_contract_type?,
                         :drop_forced_keys, :apply_named_protocol_fields, :apply_named_member_id,
                         :optional_connected_root_access_id?, :named_member_id?,
                         :apply_named_index_fields, :named_list_protocol_properties,
                         :merge_protocol_defaults,
                         :apply_named_create_parent_id, :omit_named_server_action_parent, :parent_fields,
                         :create_description, :create_properties, :caller_supplies_parent?,
                         :server_parent_type?, :without_parent_id,
                         :apply_named_idempotency_key, :idempotency_advertised?, :idempotency_description,
                         :parent_id_schema, :parent_id_description, :parent_type_names,
                         :workspace_parent_for?, :protocol_field, :read_only_target?, :endpoint_http_verb,
                         :read_http_verb?, :destructive_target?, :operation_destructive?,
                         :action_destructive?, :endpoint_destructive?, :delete_http_verb?,
                         :pure_create_name?, :destructive_hint, :open_world_hint,
                         :registration_hint_overrides,
                         :registered_tool_options, :lookup_properties, :metric_tool_options,
                         :describe_description, :show_description, :show_id_sources
  end
end
