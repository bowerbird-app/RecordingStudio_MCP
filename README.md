# Recording Studio MCP

Mount this engine on a Recording Studio host. It exposes a remote MCP HTTP endpoint. Access is user-delegated OAuth. Domain actions come from Recording Studio API. This gem is a protocol adapter. It is not a second API and not an authorization server.

People Connect an app. The app gets its own Accessible grant. MCP then uses that same grant. The app does not act as the person.

An OAuth tool call that writes through `record!`, `revise`, or `log_event!` also stores `authorized_by_type` and `authorized_by_id` on the event. Those are the class and id of the token's `OauthAuthorization#manager_actor`. The id is the record id, not a string copy. The event actor is API `write_actor` (`AccessGrant#actor`, the Accessible grant actor). When that actor is not the OAuth client, API stores the client as impersonator. `Current.actor` stays unset after the tool call. A client-credentials token has no `OauthAuthorization`, so MCP does not add those keys. Client-supplied `authorized_by_type` and `authorized_by_id` values are still removed on that client's writes, including a lone type or a lone id. MCP builds the access grant and passes the sign-in `authorized_by` into `AccessGrant`. The stamp reads that value on `record!` writes whose actor is the token's API client. The development lockfile pins API tag `v1.29.0` and Oauth tag `v0.26.0`. Other writes on the same thread are left alone. The stamp clears when the tool call ends. API `create` inserts the recording without an event. API `delete` hard-deletes the recording. RecordingStudio_api v0.21.0 defines `ResourceOperations::Base#delete_metadata` with `with_authorized_by`, and `Destroy` does not call it, so a delete still has no event row.

## What you get

A Streamable HTTP MCP endpoint on the host. Unauthenticated calls return `401` with `WWW-Authenticate` pointing at MCP's own RFC 9728 protected-resource metadata (`/.well-known/oauth-protected-resource/recording_studio_mcp`). That document sets `resource` to the MCP URL and `authorization_servers` to Oauth. Clients authorize with authorization-code + PKCE S256 against Oauth (`/oauth/authorize`). Token exchange stays on API `POST /recording_studio_api/oauth/token`. MCP authenticates the Bearer with `RecordingStudioApi.authenticate_authorization_header` and builds the same AccessGrant, passing sign-in `authorized_by`. The issued Bearer intentionally works for both that named API and that MCP path; both resolve the same AccessGrant.

Ops MCP uses the same Oauth + API stack, not a second OAuth server. An OauthClient with `api_key: "operations"` (a named API label, not a secret) authorizes at `/recording_studio_oauth/apis/operations/oauth/authorize`. The ops MCP resource is `/recording_studio_mcp/apis/operations`. Its well-known document points `authorization_servers` at `/recording_studio_oauth/apis/operations`. Token exchange is `POST /recording_studio_api/apis/operations/oauth/token`. A public token does not work on the ops MCP path, and an operations token does not work on `/recording_studio_mcp`. Public authorize, metadata, and `/recording_studio_mcp` stay as they are.

Oauth's named-API protected-resource registry still advertises only the operations API identifier. Until Oauth also registers `{mcp_mount}/apis/{api_key}` as an MCP identity, omit `resource` on ops authorize and token (blank `resource` is allowed). Public MCP `resource` is already registered and should be sent as today.

Authorization is Recording Studio Accessible through that AccessGrant. Same grant as API. No Pundit. No OAuth scopes.

Named `register_tool(operation:)` tools advertise the same protocol fields as the generic tree tools. `show`, `update`, and `destroy` require `id` (`Recording id.`). `index` lists the same optional list fields as generic `list` (`q`, `limit`, `sort`, `order`, `filter`, `pagination_token`, and `parent_id` when that generic tool offers it). Dispatch also forwards that type and operation's lookup input-contract keys (`recording_id` on `list_lists`). `type` is omitted when the registration already forces it. Gem contract or `input` properties win when they already define the same key. Dispatch already forwards `id`, those list fields, and the lookup contract keys on the named-tool path. Unknown keys are dropped.

Custom `show`, `update`, and `delete` handlers, custom capability actions, and registered endpoints that capture `:id` or `:recording_id` run through `RecordingStudioApi::HandlerGuard` before the handler. A missing `id` on show, update, or destroy is the validation error `id is required`. A foreign root, the wrong recordable type, a trashed record, and a role that is too low all return the same tool error: `Resource was not found in this API scope`. The handler does not run. `owns_scoping` on a read, and an endpoint with `scope_id: false`, still call the handler with `recording` nil. Built-in list, show, update, delete, and unflagged built-in capability actions keep the accessible-recordings lookup. A built-in capability registered with `target: :public_published` loads the id with `HandlerGuard.resolve_target!(..., target: :public_published)`, then authorizes the required role on the caller's own workspace through `HandlerGuard.capability!`. A published recording in another root can be the target. That recording is read-only. An unpublished, trashed, or unchecked id is still `Resource was not found in this API scope`. Unflagged actions do not take that path. When that id is a different type inside this grant and this API, the tool error names that type and says to use the item's `content_id`. Named grant and revoke tools on the connected root type (for example `grant_access_to_workspace` and `revoke_access_to_workspace`) leave `id` optional when this connection's grant sits on that root, and default a missing `id` to that workspace. A child id under that workspace resolves to the root. An explicit id that is not that root or a descendant is still not found. Generic `capability_action` grant/revoke still requires `id`. Other types' grant and revoke tools, and a Folder-anchored token, still require `id`. Those named workspace grant/revoke type-mismatch errors say `root_id`. Generic `capability_action` grant/revoke still says `content_id`. The HTTP API is unchanged. A type outside this API stays `Resource was not found in this API scope`. MCP has no nested tools, so `parent_recording` stays nil.

`tools/list` advertises the tools the host included on that named API's MCP server. Tools are opt-in. `describe` is always present.

Register copy and membership in the gem, then include tools on a host server. Dispatch uses `RecordingStudioApi.lookup` for the handler, input contract, output schema, sensitive flag, and API membership. Authorization stays in that handler and Accessible.

```ruby
RecordingStudioMcp.register_tool(
  name: "ping",
  endpoint: :ping,
  title: "Ping",
  description: "Confirm this named API can reach a registered endpoint.",
  input: {},
  output: "ok"
)
RecordingStudioMcp.register_type(
  type: "Page",
  description: "A page under a folder or workspace. Call describe before you write."
)
RecordingStudioMcp.register_skill(
  name: "page-desk",
  type: "Page",
  title: "Page desk",
  description: "Read and update Page records on this server.",
  body: "Use list with type Page, then show. Writes need parent_id for create.",
  tools: %w[list show create update describe]
)
RecordingStudioMcp.register_server(:public, api: :public) do
  include_tools :list, :show, :create, :update, :ping
  include_tool :secret_metric, allow_sensitive: true
  include_skills "page-desk"
end
```

This is the locked `register_tool` / `register_type` shape other gems copy. Do not add keys for parents, writable fields, or actions. Those come from Recording Studio API and Recording Studio declarations when `describe` runs.

`register_tool`:

- `name` — MCP tool name. Gems pick readable names, as much as possible in `verb_type` form (`show_press_kit`, `feature_press_kit`, `add_quote_section`). When `verb_type` does not fit, use any readable snake_case name. `RecordingStudioMcp.tool_name` is an optional helper for the `verb_type` form. `RecordingStudioMcp::ToolName.type_singular_snake(type)` and `RecordingStudioMcp::ToolName.type_public_token(type)` are public helpers for that same API public name, demodulized (`PressKit` and `FeaturedIn::PressKit` are `press_kit` and `PressKit`). They do not change `tool_name` or any tool name. Only duplicates raise. Gems whose verb already names an object (for example Press Centers' `:feature_kit` on PressCenter becoming `feature_press_kit`) pass `name:` explicitly instead of using the builder. An endpoint-target tool advertises this `name` on `tools/list` and OpenAPI `x-mcp.tools`, even when it differs from `endpoint:`. `include_tools` uses this `name`. Dispatch still looks up the named API endpoint by `endpoint:`. Generic tree tools stay `list`, `show`, `create`, `update`, `delete`, and `capability_action`.
- `title` — short label
- `description` — what the tool does, for people and agents. No Access wording. Audience values stay in this text, not an enum
- `type` — optional type when the tool is typed. For tree tools, use the recordable class name on the named API. Named typed operation tools map that class through the public-name catalog the same way generic `create` / `show` do. For `endpoint:` tools, use the MCP type (`Notification`) even when it is not a recordable. The type check uses `RecordingStudioApi.registered_endpoint` for those tools, not `recordable_registration_for`. Leave `type` out for a named capability action that runs on whichever host type the caller passes (Attachable `create_upload`, `attach`, `import_attachment`). Do not send `type: ""`. That typeless tool still requires `type` in args (`inputSchema.required`, same path as `id`). `describe` lists it under every registered type that enables the action.
- exactly one of `operation`, `action`, or `endpoint` — the lookup target
- `input` — copy overlay for descriptions and examples. When that copy and the catalog omit a description, the contract field's description is used. A string, number, or boolean contract example fills examples when nothing else set it. Required, type, and allow-blank stay on the API contract. A typed action tool uses that type's contract from `lookup.input_contract_for(type)` when the API returns one, otherwise the static `input_contract`. Docs input fields use the same fields as `tools/list`
- `output` — short result phrase. When the API or OpenAPI output schema is missing or a bare object (no properties), this phrase is `outputSchema.description` on `tools/list` and the docs page. Declared schemas with properties are left alone.

`register_type`:

- `type` — MCP type name. Recordables must also be on that named API. Endpoint-backed types must have an included `endpoint:` tool whose `register_endpoint` is on that API
- `description` — type paragraph for people and agents. No Access wording

`list`, `show`, `create`, `update`, `delete`, and `capability_action` are includable generic tools. Re-registering a tool name overrides title, description, and input copy only. Type, target, required, and non-empty rules stay on the API contract. MCP text may only describe or narrow inputs. A host override that changes type or target raises at boot.

`describe` lists the types, tools, and skills that server includes. It also returns `parent` (`root`, `allowed_parent_types`; `null` when there are no parent rules), `writable_fields` (name, required, type, allowed values, description), and `capability_actions` when that server includes `capability_action`. Type paragraphs come from `register_type`. Field types, enums, parents, and actions come from the API registration and Recording Studio. Docs type sections use that same `describe` payload.

Boot raises when a tool, type, field, or skill names something the API does not have, when a sensitive item is included without `allow_sensitive`, when an override changes a target, or when an included catalog metric is outside `catalog_metric_resources`. Run `rake recording_studio_mcp:audit` in host CI to print each server's tools and sensitive flags.

Catalogs are built at boot. `tools/list` descriptions stay short. Each session sees the tools on its named API, then filtered by grant role. Dispatch rejects a tool that is not on that session's server. Copy is reviewed code, not runtime input.

Hosts opt in to live updates with `RecordingStudioMcp.register_event`, next to skill registration. The dummy registers `recording updated` (built-in after-save trigger) and `page commented` (host `notify`). Unregistered events never notify. `notify` with an unknown name raises `ArgumentError`. Initialize advertises `resources.subscribe` only when at least one event is registered. Event registration stays in this gem; it is not an API `register_endpoint`.

```ruby
RecordingStudioMcp.register_event("recording updated") do |event|
  event.on :recording_updated
  event.types "Page", "Document"
  event.if { |recording| recording.published? }
end
RecordingStudioMcp.register_event("comment added")
RecordingStudioMcp.notify("comment added", recording: comment.recording)
```

`register_event("recording updated")` with no block is the built-in trigger for every recordable type. That same registration is the `recording.updated` MCP Event (filter `recording_id`) when `config.events_enabled` is true. This gem also registers `inbox changed` at boot. That is the `inbox.changed` MCP Event (no recording id). Subscribe with `events/subscribe` to `inbox.changed` with empty arguments. GET and `subscriptions/listen` return `405`; they do not open a live notification stream. When Notifications is installed, MCP listens on Core `after_service` for Notify and FanOut. A newly stored inbox row pushes `{changed: true, count:, event_ids:}` to that recipient. Several changes in `config.event_coalesce_window` (default 2 seconds) share one POST. The push does not include the item. A client with no webhook subscription is not pushed. Hosts without Notifications never subscribe.

ChatGPT can subscribe with `events/list`, `events/subscribe`, and `events/unsubscribe` on the same authenticated MCP endpoint. Deliveries are signed Standard Webhooks POSTs. SSE progress, `resources/subscribe`, and `notifications/resources/updated` stay as they are. Hosts add more events with `event.webhook_event(name, description:, arguments:, payload:)`.

```ruby
RecordingStudioMcp.configure do |config|
  config.events_enabled = true
  # config.event_subscription_ttl = 24.hours
  # config.event_subscriptions_per_principal = 50
  # config.event_callback_host_allowed = ->(host) { host.end_with?(".example") }
  # config.event_coalesce_window = 2.seconds
  # config.event_deliveries_per_subscription = 12
  # config.event_delivery_period = 1.minute
end
```

Run `bin/rails generate recording_studio_mcp:migrations` and `bin/rails db:migrate` so `recording_studio_mcp_event_subscriptions` and the delivery control tables exist. Configure Active Record encryption keys before setting `config.events_enabled = true`; callback secrets are encrypted. Pause POSTs without a restart with `RecordingStudioMcp::EventDeliverySwitch.disable!`. `enable!` resumes pending bursts. `config.events_enabled` stays the boot-time gate.

Accessible recordings are MCP resources at `recording://{id}`. `resources/list`, `resources/read`, and `resources/templates/list` use the same AccessGrant as tools. `resources/list` returns recordings in `id` order, 100 per page. `config.resources_page_size` changes the page size. A page with more recordings includes `nextCursor`. The last page leaves it out. The cursor is opaque. Send it back as `cursor` to read the next page. A malformed cursor is JSON-RPC `-32602`, and the error does not include the cursor. Each page loads that grant's accessible recordings again and keeps rows after the cursor id, so a cursor cannot reveal a recording outside the grant. Recordables are loaded for the recordings on that page. Skill files (`skill://…`) and MCP UI widgets (`ui://…`) are included on the first page. Later pages are recordings only. `resources/read` and `resources/templates/list` are unchanged. `resources/templates/list` still rejects a cursor. Subscribe uses the same access check. The update notification carries the URI only. `inbox://` is this account's inbox. That notice does not include the item.

A saved change (`record!`, `revise`, `log_event!`) on a subscribed recording is delivered **after commit**. Live SSE connections stay in the web process. Listeners share one Accessible scope check for that dispatch when each grant has already built its scope and the whole prime-time snapshot matches, including the parent recording, role, owner, and whether that snapshot is revoked or trashed. A grant that has not built its scope is checked on its own. A trashed or revoked snapshot is refused and is not reused. The next save checks again. The listening stream's own writer drains the queue. A slow or dead subscriber is dropped (bounded queue + write timeout). The save request does not write sockets.

Webhook subscriptions are enqueued on that save onto `recording_studio_mcp_events`. Several notices for one subscription in `event_coalesce_window` become one job. A later event after that wait re-queues a window whose job never ran. An event that arrives while a job is claiming or POSTing stays on the window and gets a follow-up POST. A failed enqueue leaves that window unscheduled. A subscription that has already posted `event_deliveries_per_subscription` times in `event_delivery_period` waits; the notice is not dropped. The job arguments are the subscription id, the recording id (or inbox actor type and id), and the event id. The request does not build the JSON body. `DeliverEventWebhookJob` loads the subscription and the grant again, then checks the same Accessible rules used at subscribe. It checks the runtime delivery switch again before POST. Inbox watches check the connected person through Accessible. Subscribe and SSE also use the live grant's role and scope. A rebuilt job grant with no credential skips that grant check so it does not follow the OAuth app owner. Only then does it build the body and post. Delivery is at-least-once. A retried job posts again with the same webhook-id, and the check runs again on that attempt. A skipped delivery logs a reason and records `last_error` (and a failure count, except TTL expiry, an already-inactive row, or a missing subscription). A missing subscription, a revoked or trashed grant, or a person who can no longer watch is not posted. A row past `expires_at` is marked `expired` instead of left `active`.

Subscriptions are process-local. On Postgres, MCP fans out `LISTEN`/`NOTIFY` with the event name and recording id. Each process re-checks access for its local subscribers, once per access grant. Other databases stay in-process: a save on worker B does not reach a subscriber on worker A.

`tools/call` does not need `Mcp-Session-Id`. Initialize on `2025-03-26`, `2025-06-18`, and `2025-11-25` still returns that header. GET and `subscriptions/listen` return `405` and do not open a live notification stream. The in-memory connection store is per process. `2026-07-28` initialize does not open a session. Connector drops during ordinary tool calls are not this store.

The Postgres LISTEN thread starts only in server or worker processes, and only when `config.events_enabled` is true. Loading Recording Studio Notifications does not start it. It does not start in `rails console`, `rails runner`, or Rake tasks (including `db:migrate`). Set `RECORDING_STUDIO_MCP_POSTGRES_BUS=1` to force it on (including when events are off), or `RECORDING_STUDIO_MCP_POSTGRES_BUS=0` to keep it off. LISTEN uses a dedicated Postgres connection from the same database config. It does not check a connection out of the Active Record request pool. `start!` returns after this process has issued `LISTEN`, and `listening?` is true only then, so a publish in the same process cannot miss the socket. On process exit the bus stops the thread and releases that dedicated connection. Forked children drop the inherited listen socket without finishing it, so the parent's backend stays open. Dropped LISTEN connections log and reconnect with bounded backoff until `stop!`.

Tree hosts register types with `register_type` and include generic tools on `register_server`. Every role on that server sees the same included tools: `list` when a type enables `index`, `show` when a type enables `show`, `create` when a type enables `create`, `update` when a type enables `update`, `delete` when a type enables `destroy`, and `capability_action` when a type lists a registered capability action. `describe` and `read_skill` are always listed. Authorization stays on `tools/call`. An over-role call is a tool error with the Recording Studio API authorization message, not `Unknown tool` and not `Resource was not found in this API scope`. `read_skill` returns the text of a skill this connection can already see. Unknown and hidden names return `Skill was not found`. Endpoint tools list only when the host included them. Grants that do not report a role keep the included surface for that named API. Each tool's `type` enum is the types that allow that operation. A typeless action tool lists only the types that enable that action, adds `Enabled on` those types to the description, and the tool is omitted when none do. An unknown capability action lists the registered MCP tool names for that type. A contract failure names the MCP tool. `describe` and `capability_action` still list every registered type. Call `describe` for the type paragraph, included tools, skills via read_skill, relationships, allowed parents, writable fields, and available actions. Docs pages still list operations, writable field names, sortable fields, required fields, allowed values, output keys, extra fields, allowed children, enabled capability action input contracts, and parent rules. The `type` enum, that describe output, docs tool names, allowed-type errors, and resource reads use a short public name. `RecordingStudioPresskits::PressKit` shows as `PressKit`, so a docs action is `set_embargo_press_kit` and `capability_action` takes `type: PressKit`. MCP reads `registration.public_name` for recordable types. Endpoint-backed types use the MCP `register_type` name. Tool results use that public name for `type` and `recordable_type`, including `records` rows and nested records. An unregistered type string stays as the API sent it. An untitled resource name is the public name, a space, and the recording id. A blank `public_name:` is the class name without its namespace, because API stores that string. Tree tools accept that public name. A full class name such as `RecordingStudioPresskits::PressKit` is rejected, and the unknown-type error lists the allowed public names. Callers must send the public name. A resource name resolves only when it is that same public name, so `press_kits` does not select `PressKit`. Public and operations APIs keep separate maps. API raises `ConfigurationError` at boot when two types on one named API share a public name. Unknown type or action errors name the allowed set. Domain failures that the dispatcher maps (`RecordingStudioApi` tool errors, `ActiveRecord::RecordInvalid`, `RecordingStudio::AuthorizationError`, `RecordingStudio::ActorRequired`, `RecordingStudio::InvalidParent`, `RecordingStudio::Denial`) return a tool result with `isError`. Actor failures say actor is required. Parent failures name `parent_id`. A plan denial uses `RecordingStudioApi::BillingDenial.interpret` when the code is registered. When the error already has `details` (field names, `parent_id`), that payload is on `structuredContent.details`. `ActiveRecord::RecordNotFound` during `tools/call` is the tool error `Resource was not found in this API scope`. A database deadlock, lock wait timeout, or lock-timeout cancel during `tools/call` is a tool result with `isError` and the text `Another change to this item is in progress. Try again.` Other unexpected errors during `tools/call` are a tool result with `isError` and the text `Internal error`. The log line is the exception class only. JSON-RPC `-32603` remains for unexpected errors outside `tools/call`. A create that reports `We couldn't find that parent, or you don't have access to it.` also lists the allowed parent types and, when the workspace is one of them, its id. A blank `parent_id` on create uses that workspace when it is an allowed parent, and `parent_id` is then optional. When the API catalog entry for that create says `parent` is `server`, MCP leaves `parent_id` out of the input and does not send one. A value the caller still sends is ignored. Named create tools and creating actions accept `idempotency_key`. `describe` lists those names in `repeat_safe`. Initialize instructions name only the tools that `tools/list` advertises. Records nest by `parent_id`. `root_id` is the workspace, not the parent record. When `list` advertises `parent_id`, walk down with that argument, then `show`. Builtin API index does not filter by `parent_id`. Hosts that run Presskits or Support set `config.list_parent_id_types` to those index types.

`operations: []` is blank, so the API normalizes it to `index`, `show`, `create`, `update`, and `destroy`. MCP then treats `destroy` as allowed for that type when `delete` is included. On the public API, `operations: nil` takes that same path. On a named API, `operations: nil` follows `default_access`. Read-only (the named-API default) stores `index` and `show`, so included `delete` still does not advertise for those types. Read-write stores all five. `operations: []` is not `nil`, so a read-only named API still expands it to all five.

When `RecordingStudioApi.register_resource_handler` is set for `show`, `update`, or `delete`, MCP scopes the recording with `RecordingStudioApi::HandlerGuard` before the handler runs. A blank `id` is `id is required`. A missing or out-of-scope id returns `Resource was not found in this API scope` and the handler does not run. An in-scope over-role call returns the Recording Studio API authorization message. `index` and `create` stay unscoped. Custom create passes the client `parent_id` with `recording` and `parent_recording` nil, so the handler scopes that parent. A create whose catalog entry says `parent` is `server` passes a nil `parent_id`. A custom capability action rejects an unknown top-level argument and runs its input contract only after the guard allows the call. An id outside this API scope is still `Resource was not found in this API scope` when that call also sends an unknown argument. Types without a handler still load through the grant's scoped recordings, except a built-in `target: :public_published` action, which uses `HandlerGuard.resolve_target!`.

A built-in capability action that returns a recording is serialized with that call's access grant, scoped recordings, and arguments. That is the same grant `show` uses. Fields that depend on the grant are in the tool result.

Create and update send writable fields at the request root (`title`, not `attributes`). `update` rejects immutable, create-only fields with `cannot be changed on update` and lists the fields that update allows. `list` accepts `pagination_token` from `meta.next_pagination_token`. It advertises `parent_id` only when `config.list_parent_id_types` names a type that allows index. Hosts that run Presskits or Support set that list. Hosts may set `describe_payload` to a callable that receives the default `describe` hash and returns a replacement.

A second `create` with the same `idempotency_key`, or the same `Idempotency-Key` header, returns the first record and does not create another one. A custom create handler uses `RecordingStudioApi::Idempotency.replay` and compares `RecordingStudioApi::IdempotencyStore.fingerprint` of the method, path, and effective input. The same key with a different input is an error. `capability_action` takes an optional `idempotency_key`, or the same header. A key inside `params` is removed before the action contract and still counts when the argument and the header are absent. An action flagged `creates: true`, or a resource handler flagged `creates: true`, replays through that same API entry and the same fingerprint. The same key and the same input return the first result and do not create another record. A new key runs the action again. The same key with different input returns a tool error, code `idempotency_key_reused`, message `Idempotency key already used with different parameters`. `idempotency_key` and a stripped `authorized_by` are left out of the fingerprint. A stored result with no fingerprint still replays. The fingerprint is not written to usage logs. An action that is not flagged ignores the key. A different action or record is a separate replay. It runs. Public and operations tokens do not share stored results. Tool results use the registered public name for `type` and `recordable_type`. An unregistered value that contains `::` shows its last segment, such as `Attachment` or `Location`. Nested items such as attachments and locations are managed through the parent type's tools, not as their own types. `describe` says that in `nesting`. Any other unregistered string stays as the API sent it. Callers send the public name. A name that is not registered is an unknown type error.

The `create` input schema keeps `type`, `idempotency_key`, and `parent_id` when a creatable type still takes a caller parent. A create whose catalog entry says `parent` is `server` leaves `parent_id` out of that type's branch, and out of the tool when every creatable type is server-parent. `type` is the only top-level required argument. Each creatable type that has required fields adds an `allOf` branch. Its `if` matches `type`. Its `then` lists that type's required fields. That branch lists the required fields from the same field list `describe` uses. Other writable fields stay allowed. A writable field keeps nested schema from its declaration, including `properties`, `items`, `additionalProperties`, `required`, and `examples`. `describe` returns that schema on the field. Create lists it on required fields and on optional fields that declare nested schema. Update lists it on writable fields that declare nested schema. Action tools set `additionalProperties` to false on `inputSchema`. That includes `capability_action`, a named capability action, and a custom member handler. `tools/list` and the docs spec publish that schema. An unknown top-level key returns the same tool error as an unknown create field. The message names the keys and lists the writable fields. `id`, `type`, `action`, `parent_id`, `params`, and `idempotency_key` stay accepted. A client `authorized_by_type` or `authorized_by_id` is still removed and is not an error.

Catalog-only hosts register `RecordingStudioApi.register_endpoint` routes, then `RecordingStudioMcp.register_tool` with `endpoint:`, and include those names on `register_server` with no generic tree tools. A typed endpoint tool also calls `register_type`. It does not need `register_recordable_type_api`. They get `describe` plus the included endpoint tools. The advertised MCP name is `register_tool`'s `name`. A host that includes `show_current_workspace` for `endpoint: :show_current_identity` lists and calls `show_current_workspace`. The JSON endpoint id stays `show_current_identity`. Path tokens, OpenAPI query parameters, and `input_contract` fields become `inputSchema` arguments. An endpoint that omits those, such as a Users write route with only a summary, advertises no body fields. The handler can still accept them. Put writable fields on `input_contract` in the gem that registers the endpoint.

When RecordingStudio MCP UI is loaded, an endpoint with `ui:` that resolves to a registered widget advertises `_meta.ui.resourceUri` as `ui://…?v=<digest>` of the packaged HTML. Named CRUD tools (`show_press_kit`, create, update) do the same when the type registration sets per-operation `ui:` (`operations: { show: { ui: ... }, create: {...}, update: {...} }`). The first `resources/list` page and `resources/read` serve that same URI. Later `resources/list` pages do not repeat it. `resources/read` also accepts the bare `ui://` path. A grant sees a widget only when `actions_for_ui` allows it on that named API. Widget buttons call the real API tool name. An MCP App widget may call any tool from that grant's `tools/list` with `callServerTool`. That call uses the same OAuth grant, Accessible checks, `HandlerGuard`, `authorized_by` stripping, and usage-log rules as a model `tools/call`. Tokens, tool arguments, and SSE payloads are not stored. MCP UI is optional. Without it, tools and resources stay the same. Hosts that want widgets pin `recording_studio_mcp_ui` to tag `v0.10.0`.

### File inputs

An endpoint can opt in to top-level file inputs through its openapi metadata. Clients pass a file as `{ download_url, file_id, mime_type?, file_name? }`:

```ruby
RecordingStudioApi.register_endpoint(
  :site_settings_update,
  http_verb: :patch,
  path: "site_settings",
  handler: Update,
  openapi: {
    "x-mcp-file-params": {
      square_logo_file: { nullable: true, description: "Square logo, or null to remove it." }
    }
  }
)
```

`x-mcp-file-params` is a list of field names, or a hash of name => options. `nullable: true` makes the field `["object", "null"]`. `required: true` adds the field to `inputSchema.required`. `description` is copied onto the field. Each field's `inputSchema` property is an object with string properties `download_url`, `file_id`, `mime_type`, and `file_name`. That object requires `download_url` and `file_id`. A declared field replaces any `input_contract` field of the same name. Endpoints without the key are unchanged.

A top-level input property is a file field when its schema type includes `object` and its properties include both `download_url` and `file_id`. `FileParams` is the only code that decides this. Endpoint tools opt in with `x-mcp-file-params`, which builds that object. A registered tool opts in by putting that object on a contract field. Attachable uses `RecordingStudioAttachable::McpCopy.upload_file_field` on the field `file`. An action contract stores the field as `type: :hash`. `required: true` or `required: false` says whether the argument is required. A `required` array on the object is kept. When that array is absent, the object requires `download_url` and `file_id`. MCP does not match host type names. Only top-level fields are file inputs.

Those tools set `_meta["openai/fileParams"]` to the file field names. An existing `_meta` value, including `ui.resourceUri`, stays on the tool. ChatGPT sends `{ download_url, file_id, mime_type, file_name }` on each named field. `download_url` is a short-lived bearer URL. The host handler fetches it. MCP does not download the file. `url` and `data` stay as the contract defines them. The file field is optional unless the contract sets `required: true`.

Usage logs store the tool name and leave out arguments, so `download_url` is not logged. Tool errors that MCP builds replace that URL with `[redacted]`.

Mixed hosts include generic tools, metric tool names, and endpoint tools on the same server. Every role on that server sees the same included tools. An endpoint is advertised only when its name is one MCP tool token (`[A-Za-z][A-Za-z0-9_.-]*`). Names such as `bad name` and `1bad` are skipped. Dotted names such as `presskits.edit` stay. Names that match a tree tool (`list`, `show`, `create`, `update`, `delete`, `capability_action`, `describe`) are skipped too, so `tools/list` still succeeds. A Workspace `ping` endpoint stays a tool when included. The JSON-RPC `ping` method is separate and is not that tool. An endpoint whose name matches a recordable or API metric tool keeps the endpoint. The metric tool is skipped and logged. `tools/list` still succeeds.

Recordable metrics opt in on the named API. MCP does not grow a second registration API, and it does not call `RecordingStudioMetrics::Api.register!` for these tools.

```ruby
RecordingStudioApi.register_recordable_type_api(
  "Folder",
  metrics: %w[folders.total folders.created_over_time]
)
```

The tool name is the metric identifier with its single dot replaced by a hyphen. The result must match `[a-z][a-z0-9_]*-[a-z][a-z0-9_]*` and be at most 64 characters. MCP does not parse the tool name back to the identifier. The call uses the registry name stored on the tool.

| Metric identifier | MCP tool |
| --- | --- |
| `folders.total` | `folders-total` |
| `folders.created_over_time` | `folders-created_over_time` |
| `metric_samples.total` | `metric_samples-total` |

Each tool's arguments are that metric's registry parameters. A plain count has the list filters only. A timeseries adds `from`, `to`, `interval`, and `group_by`, and those last two keep the catalog enum. `start` and `start_at` are accepted as aliases of `from` when `from` is a parameter. `end` and `end_at` are accepted as aliases of `to` when `to` is a parameter. List filters are one `filter` object whose keys are attribute names (`{ "name": "Ada" }`). That object is what the API reads as `params[:filter]`. A literal `filter[name]` argument is rejected. An unknown filter key comes back as the API error `Unknown filters: ...`. When any recordable metric tool is advertised, initialize adds one sentence telling clients to pass list filters as that object. When none are advertised, that sentence is absent.

A recordable metric tool is advertised only when the host included it, that type enables index, and the access grant can view its scope. A guest does not see these tools. A delegated token returns 401 `invalid_token` when its Access row is deleted or its access recording is trashed. A client-credentials token whose Access row is deleted, while the access recording is still there, still authenticates. The role is nil, so these tools stay off `tools/list`, `describe` stays, and tree reads such as `list` do not. Endpoint tools still list. A voided authorization returns 401 `invalid_token`. A metric whose tool name is not a valid hyphenated name is skipped and logged. An unregistered allowlisted name is skipped the same way. The other tools still list.

Site-usage `operations_metrics_index` and `operations_metrics_show` stay registered endpoint tools. Calling a recordable metric tool runs `RecordingStudioApi::Services::ResourceMetrics::Show`, the same authorize-then-filter path as `GET /:resource/metrics/:name`.

Metrics exposed on the named API also become includable read-only tools. The tool name is the identifier with its dot replaced by a hyphen, same rule as a recordable metric tool. Include that hyphenated name on the server. This gem's operations metrics (`mcp_calls-*` and `mcp_subscriptions-failing`) and diagnostic tools (`mcp_error_summary`, `mcp_failed_calls`, `mcp_failing_subscriptions`) also live on `RecordingStudioMcp::McpCopy`. Hosts splat that list instead of repeating the names:

```ruby
RecordingStudioMcp.register_server(:operations, api: :operations, allow_sensitive: true) do
  include_tools :list, :show, *RecordingStudioMcp::McpCopy.tool_names
end
```

Literal hyphenated names still work. `tools/list` uses the MCP copy on `McpCopy` (how to call the tool). HTTP `GET /metrics/...` uses the plain titles and descriptions on `Metrics.register`. MCP lists included metrics that `RecordingStudioMetrics::Api::DiscoveryHandler` still allows for the current grant, and from definitions exposed on that API when there is no grant. Calling one runs `RecordingStudioMetrics::Api::ExecuteHandler`. Authorization stays in the metric's `api_authorize` and the grant. MCP does not apply the recordable view check to these tools. A metric the grant cannot run is left off `tools/list`. Calling that name returns `Unknown tool ... Allowed tools: ...`. That hide-on-list behavior is intended.

A timeseries tool takes `from` and `to`. `start` and `start_at` are the same as `from`. `end` and `end_at` are the same as `to`. `interval` is present when the metric has supported intervals. `group_by` is present when the metric has group columns. Metric filters are one `filters` object. The input schema sets `additionalProperties` to false. Unknown arguments return a tool error instead of being ignored.

`config.catalog_metric_resources` limits which resources get these tools. Leave it unset and every metric exposed on the named API may be included by name. Set it to a list of resource names, such as `%w[users]`, to advertise only those. An empty list advertises none. Including a catalog metric the allowlist excludes fails at boot. `operations_metrics_index` and `operations_metrics_show` stay either way.

```ruby
config.catalog_metric_resources = %w[mcp_calls]
```

Tree tools stay parameterized over the recordable tree. They are not one MCP tool per OpenAPI path. Registered endpoints are a different registry. Each one is its own tool.

Tool results include MCP `structuredContent` as an object. A failed tool call (`isError: true`) returns the friendly text on `content` and omits `structuredContent`, so the payload cannot disagree with that tool's `outputSchema`. The visible text ends with `Send a support ticket about this problem?` except on a support-ticket tool. The sentence is added once. A message with no ending punctuation gets a period first. An unknown tool name is a short message plus a closest allowed-tool suggestion when there is one. An array result is wrapped as `{ "records": [...] }`, the same shape as `list`. The initialize `instructions` match the grant's surface. Hosts may set `instructions_suffix`. It is shown under Guides. On the docs page the callable receives no grant. Initialize `instructions` and the docs Overview are the same text for that surface. Tools include display titles. Annotations mark reads, writes, retries (`idempotentHint`), destructive writes (`destructiveHint`), and whether a tool reaches outside the Studio (`openWorldHint`). Read-only tools are `destructiveHint: false` and `openWorldHint: false`. Writes default to `openWorldHint: true`. Create and add default to `destructiveHint: false`. Update, delete, and other non-create writes default to `destructiveHint: true`. A GET or HEAD endpoint tool is `readOnlyHint: true`. POST, PUT, PATCH, and DELETE stay writes. `register_tool` accepts `destructive:` and `open_world:` to override either hint. The hint does not authorize the call. `capability_action` is `readOnlyHint: false` and `destructiveHint: true` even when the only enabled action is a view-only `ping`. The server reports `tools.listChanged: true`. A live session that has already called `tools/list` or `tools/call` receives `notifications/tools/list_changed` on the next `tools/list` or `tools/call` when the named API or the catalog generation changes. A tool call does not rebuild the tool list to check. The notice goes out on that process's listen stream, including `subscriptions/listen` on protocol `2026-07-28`. A client that is not listening does not receive it. A deploy drops in-memory sessions, so the notice does not cross a restart. Reconnect after a deploy when the app ignores the notice.

Handlers call the same API resource actions, capability actions, and registered endpoint handlers. MCP does not serve records when API access is disabled.

Staff register the client in Oauth. There is no Dynamic Client Registration.

## Skills

Domain gems own the `SKILL.md` files. They register those files as candidates. `RecordingStudioMcp` keeps the registry and speaks MCP. It chooses which registered skills the current client may see. The client sees that filtered set.

Registering a skill stores a candidate. Exposure is a separate decision.

A domain gem registers the file it ships.

```ruby
RecordingStudioMcp.register_skill(
  name: "research-publications",
  path: RecordingStudioPublications::Engine.root.join(
    "skills/research-publications/SKILL.md"
  )
)
```

`available_if` is optional. Leave it out and the skill is available. The proc receives the current `access_grant` and allows the skill only when it returns `true`.

```ruby
RecordingStudioMcp.register_skill(
  name: "research-publications",
  path: ".../SKILL.md",
  available_if: ->(access_grant:) { true }
)
```

`config.skill_policy` is the host filter. Leave it unset and every available skill may be exposed. The proc receives the skill and the current `access_grant`.

```ruby
config.skill_policy = ->(skill:, access_grant:) { true }
```

A skill is exposed when it is registered, `available_if` allows it, and `skill_policy` allows it. `skills/list`, `skills/get`, and `resources/read` share that decision. The resource URI is `skill://<name>/SKILL.md`. `skills/list` omits a hidden skill. The same URI then fails for `skills/get` and `resources/read`.

## Transport checks

Native clients may omit `Origin`. When a browser sends `Origin`, it must match the MCP host origin or an entry in `allowed_origins`; otherwise MCP returns `403`. Configure additional trusted browser origins in `config/initializers/recording_studio_mcp.rb`.

After initialize, or after `server/discover`, clients send the negotiated version in `MCP-Protocol-Version`. They may repeat it in `params._meta["io.modelcontextprotocol/protocolVersion"]`. A missing header uses that `_meta` version, then MCP's `2025-03-26` backwards-compatible default. Unsupported versions return `400`. A header that disagrees with that `_meta` key returns JSON-RPC `-32020`.

`server/discover` is the `2026-07-28` DiscoverResult: `supportedVersions` lists `2025-03-26`, `2025-06-18`, `2025-11-25`, and `2026-07-28`; `capabilities` and `instructions` match initialize; `serverInfo` lives under result `_meta`.

On `2025-03-26`, `2025-06-18`, and `2025-11-25`, GET returns `405`. It is not a notification stream. Initialize still returns `Mcp-Session-Id`. Clients may still call `resources/subscribe` and `resources/unsubscribe` by URI as JSON-RPC. An unknown or inaccessible subscribe URI returns `-32002`.

On `2026-07-28`, GET and `subscriptions/listen` return `405`. Clients cannot open a live notification stream. `resources/subscribe` is not a method on this revision. `resources/read` not found is `-32602`. Cacheable result fields are only on this revision.

## Progress notifications

A `tools/call` may stream Server-Sent Events on that same POST when **both** are true:

- `params._meta.progressToken` is a string or an integer
- the `Accept` header includes `text/event-stream`

Anything else, including `tools/list`, `ping`, a missing/null/wrong-type token, or a client that only sends `*/*`, stays today's single JSON body. A bad token is ignored: the tool still runs, with no progress and no error.

Streamed calls share the JSON dispatcher, authorization, serializers, and error mapping. Progress messages are `notifications/progress` with **no JSON-RPC `id`**. They echo the token. The last SSE event is the JSON-RPC result or error with the original request `id`, then the stream closes.

MCP uses a **Rack streaming response body** (`response_body` assigned an enumerable `SseStreamBody`), not `ActionController::Live`. Live would wrap every MCP action in an extra thread and change JSON-only calls. The enumerable runs after filters and auth, writes each SSE frame as the tool produces it, then closes. Puma emits those chunks without waiting for the handler to finish.

Auth, origin checks, API availability, and rate limits run **before** the stream opens. Unauthorized or disabled-API requests stay JSON.

`RecordingStudioApi` handler contexts accept an optional `progress_reporter`. MCP passes the per-request context when a `tools/call` is streaming (progress token + SSE). REST and JSON-only MCP calls leave it `nil`. Handlers call `context.progress(current:, total:, message:)` and `context.cancelled?`. Those methods no-op / return false without a reporter. MCP does not monkey-patch API classes.

If the client disconnects, MCP stops writing, marks the context disconnected, and closes the writer. Handlers stop only if they check `cancelled?`. Completed work is not rolled back. `notifications/cancelled` is unchanged (accepted notification, no body).

Each POST still writes **one** usage log. Streamed duration is until completion or disconnect. Tokens, tool arguments, and SSE payloads are not stored.

### Host / proxy buffering

Progress is useless if a proxy holds the body until the tool finishes. For the dummy app under Puma:

```bash
curl -N --no-buffer \
  -H "Authorization: Bearer $TOKEN" \
  -H "Accept: application/json, text/event-stream" \
  -H "Content-Type: application/json" \
  -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"demo_progress","arguments":{},"_meta":{"progressToken":"walk-1"}}}' \
  http://127.0.0.1:3000/recording_studio_mcp
```

Use `-N` / `--no-buffer`. Set these so frames leave the process as they are written:

- MCP already sends `Content-Type: text/event-stream`, `Cache-Control: no-cache, no-store`, and `X-Accel-Buffering: no` (nginx).
- Do not put `Rack::Deflater` or ETag middleware in front of MCP. `no-store` skips Rails ETag buffering; gzip still buffers.
- ngrok: no extra flag. If a TLS proxy buffers, disable proxy buffering for this path.
- Puma workers/threads: one in-flight streamed call occupies that thread until it ends.

The dummy host registers `demo_progress` through `RecordingStudioApi.register_endpoint` (five delayed steps). That tool is dummy-only, not part of this gem’s production tree. Dummy also registers `recording updated` and `page commented`, and sets `events_enabled`. **Pages** lists pages the signed-in person can see. Each row has an inline save form (same `revise` path as home **Edit recording**) so ChatGPT webhook subscribers get `recording.updated`. GET and `subscriptions/listen` return `405`. **Ping watchers** still fires a custom in-process event. **Webhook inbox** at `/mcp_event_receiver` is a local signed receiver.

## Install

1. Add the gem. Pin Recording Studio `>= 7.0, < 8.0` (development tag `v7.8.0`; API 1.21.3 needs `>= 7.7`), API `>= 1.29.0, < 2.0` (git tag `v1.29.0`), Oauth `>= 0.22.0, < 1.0` (development tag `v0.26.0`), Accessible `>= 0.50.0, < 2.0` (development tag `v0.58.0`), Cache `v0.8.0`, Admin `>= 2.19.0, < 3.0` (development tag `v2.20.0`; API 1.21.3 needs `>= 2.19`), Site Settings `v0.7.0`, Attachable `v0.34.0`, Trashable `v1.3.0` (`require: false`), Moveable `v6.1.0`, Icons `v0.5.0`, Metrics `>= 0.9.0, < 1.0` (git tag `v0.10.0`), Logs `>= 0.8.0, < 1.0` (git tag `v0.9.0`), and Flatpack `v0.2.0`. Dummy also pins Root Switchable `v0.17.0`. Add `config/recording_studio_api.yml`. API 1.21.3 loads that file at boot. MCP UI is optional and is not a gemspec dependency. Hosts that want widgets pin `recording_studio_mcp_ui` to tag `v0.10.0`. Then pass `ui:` on the API operation, or per-operation `ui:` on a type registration for named CRUD tools, and register the widget in MCP UI. Nothing else to wire.
2. Install and mount API and Oauth first. Allow `RecordingStudioOauth::OauthAuthorization` in Accessible `access_actor_types`.
3. Run `bin/rails generate recording_studio_mcp:install`.
4. Draw Oauth origin well-known: `RecordingStudioOauth::ProtectedResourceRegistry.draw_origin_well_known(self)`. Draw named-API MCP metadata first: `RecordingStudioMcp.draw_named_api_well_known(self)`. Or alias `/.well-known/oauth-protected-resource/recording_studio_mcp` to MCP's metadata controller. ChatGPT and API clients keep using `/recording_studio_oauth/.well-known/oauth-protected-resource`.
5. Register a public PKCE OauthClient for the MCP app. People Connect. Then call MCP with the issued Bearer token. For staff/ops MCP, register an operations OauthClient (`api_key: "operations"`) and Connect at `/recording_studio_oauth/apis/operations/oauth/authorize`. Point the client at `/recording_studio_mcp/apis/operations`.
6. Mount live MCP docs for a named API. The gem owns the controller and views. The host owns the path and the gate. Every MCP docs route shares one `documentation_enabled` flag and one `documentation_access` gate.

```ruby
recording_studio_mcp_docs_for :operations,
  at: "/admin/operations-api/mcp-docs",
  as: :operations_api_mcp_docs
recording_studio_mcp_docs_for :public,
  at: "/admin/public-api/mcp-docs",
  as: :public_api_mcp_docs

RecordingStudioMcp.configure do |config|
  config.documentation_enabled = true
  config.documentation_layout_name = "recording_studio/default_layout"
  config.documentation_access = lambda do |controller:, actor:, api:|
    FeaturedIn::AdminRootDocumentationAccess.allowed?(
      controller: controller,
      actor: actor,
      api: api
    )
  end
end
```

`documentation_access` is `:public`, `:authenticated`, or a callable. Missing actor is `401`. A signed-in actor the callable rejects is `403`. Disabled docs are `404`. The gem does not call Accessible. Once the host gate allows the request, the page shows that named API's full tool list, the same way Scalar shows the full OpenAPI document. It is not filtered to `tools/list` for a grant.

Or generate the same routes:

```sh
bin/rails generate recording_studio_mcp:mcp_docs operations_api \
  --mount-path=/admin/operations-api/mcp-docs \
  --api-surface=operations \
  --layout=recording_studio/default_layout
```

After boot, this engine writes `RecordingStudioOauth.configuration.mcp_mount_path` to MCP's own mount path (`ProtectedResourceMetadata.mcp_mount_path`, default `/recording_studio_mcp`) so Oauth authorize accepts that MCP resource identity. Named-API MCP identities live at `{mcp_mount_path}/apis/{api_key}`. Change MCP's `mcp_mount_path` if you mount the engine somewhere else. Do not change Oauth for this.

Host authentication stays on the host. Dummy uses Devise. Do not add Users as a dependency of this gem.

This gem ships no end-user product UI. Staff admin is the MCP section when `recording_studio_admin` is mounted. Dummy host chrome may use Flatpack. Oauth owns Connect screens.

## Admin

Staff admin is the MCP admin section. Ops MCP lists `/recording_studio_mcp/apis/operations` and its well-known path, and reminds staff to register ChatGPT and Grok Bot in Registered apps with `api_key: "operations"`. Do not seed those OauthClients. Event callbacks and Failing subscriptions sit on the compact row at the top. Event callbacks shows Sending, Paused, or Off at boot. Failing subscriptions is the live count of open callbacks that bounced, and it opens a table of those subscriptions. Ops MCP, Failed tools, and Usage stay in the card grid below. The Usage widget charts calls from the last 4 weeks and opens the Usage screen. Failed tools lists `tools/call` failures by name from daily totals and opens Usage filtered to failed `tools/call` rows. Usage lists each call. Date range, group by, and status sit on the screen. Failed and method stay in the filter modal. The Usage chart uses the screen's filtered call list. Registered apps opens Oauth's section. It is not the `/docs/mcp` probe. Public MCP and Workspace stay unchanged.

Each authenticated or failed POST to the MCP endpoint writes one usage log. The row stores the method, the tool or skill name, the status, the duration, the API client id, and the named API `api_key`. Failed rows also store `error_code`, `error_class` for unexpected exceptions, and a truncated, scrubbed `error_message`. It does not store the token, client secrets, webhook signing keys, or the tool arguments. The usage log table is unpartitioned with a UUID primary key. RecordingStudioLogs registers it (`partition_interval: nil`, retention from `config.usage_log_retention`, default 30 days, no root column) and aggregates UTC days into the existing `recording_studio_mcp_usage_daily_metrics` table (`mcp/usage_daily`, grouped by method and name, summing stored generated `failed_count` and `rate_limited_count`). Hosts also need Logs run-table migrations. Schedule Logs `AggregationJob` (`aggregate_due!`) and `ReconciliationJob`. An ActiveJob backend must process the `:default` queue (`AggregatePeriodJob` is enqueued per insert). Run `RecordingStudioLogs.backfill!("mcp/usage_daily", from: 29.days.ago.to_date, to: Date.current)` once; it is not a recurring job. Existing daily rows are host-time-zone days; new ones are UTC days. Raw logs are pruned only if the host schedules Logs `RetentionCleanupJob`. Set `config.usage_log_retention` to a positive duration, such as `90.days`, to keep raw rows longer. A value that is not a positive duration raises at boot. Leaving it unset keeps 30 days. Do not schedule Logs partition jobs for this table. Do not schedule `rake recording_studio_mcp:maintain_usage`.

The engine registers `:mcp_calls` with Recording Studio Metrics (`blast_radius: :site`, operations only) on `UsageDailyMetric`. Logs MetricsBridge does not auto-publish that summary: the log has no root column. `api_authorize` uses `RecordingStudioMcp::Api::Access.can_view?` (AdminRoot Accessible `:view`). This gem does not call `RecordingStudioMetrics::Api.register!`. The host registers Metrics endpoints once:

```ruby
RecordingStudioMetrics::Api.register!(api: :operations)
```

Paths on the operations API: `GET /metrics` and `GET /metrics/mcp_calls/:name` (`over_time`, `failed_over_time`, `by_tool`, `failed_by_tool`, `by_method`, `rate_limited`, `latency_by_tool`). `latency_by_tool` returns p95 and max `duration_ms` per tool from usage logs in the last 24 hours. `GET /metrics/mcp_subscriptions/failing` counts active, unexpired event subscriptions with `failure_count > 0`. Those subscriptions turn inactive after 5 failures in a row.

The gem also registers read-only operations endpoints `mcp_error_summary`, `mcp_failed_calls`, and `mcp_failing_subscriptions`. Include those names on the operations MCP server. Handlers call `RecordingStudioMcp::Api::Access.can_view?`. A public token cannot list or call them.

Endpoint tools take the endpoint's OpenAPI query parameters as arguments with the same names. On MCP, `operations_metrics_show` takes `resource`, `name`, `from`, `to` (or `start`, `end`), `interval`, `group_by`, `timezone`, and `filters`. `operations_metrics_index` takes `filters` (`{ "resource": "mcp_calls" }`). Metrics errors such as a `from`/`start` conflict or an unsupported `group_by` come back as tool errors.

```bash
bin/rails generate recording_studio_mcp:migrations
bin/rails db:migrate
```

1. Allow the section on the admin root.

```ruby
recording_studio_admin_sections do
  section :mcp
end
```

2. Link MCP from the admin home section.

```ruby
link :mcp, text: "MCP", url: ->(context) { context.admin_section_path("mcp") }
```

## Watching a recording (dummy)

Sign in, Connect Seed MCP App, mint a token on `/docs/mcp`, then subscribe with `events/subscribe`. GET and `subscriptions/listen` return `405` on `/recording_studio_mcp` and `/recording_studio_mcp/apis/operations`. Clients cannot open a live notification stream. Use the webhook inbox at `/mcp_event_receiver` for `recording.updated`.

## MCP reference docs

Hosts mount **live** docs with `recording_studio_mcp_docs_for`. That page builds an OpenAPI 3.1 document from the host catalog for the named API on each request and renders it with vendored Redoc. Tools and server instructions stay in sync with what the host registered. The Recording resource is not in this document. `resources/list` and `resources/read` are unchanged. There is no committed snapshot. The Redoc sidebar lists each tool tag once. `Overview` is first, then the remaining tags in alphabetical order. `Other tools` is last. There is no Core group and no Tools group. Ping and the general tools sit under Overview. Tags are not wrapped in Endpoints, Metrics, or Types groups. The sidebar lists exactly the live tools for that named API, the same set `tools/list` returns with no grant. Named typed tools sit under that type's tag. A typeless named action tool uses that action's OpenAPI tags, then `tag.group`, the same order as endpoint tools, and stays under Overview when neither is set. Generic tree tools sit under Overview. Capability actions without `register_tool` are not sidebar tools. They stay on `capability_action` and in `describe`. Callers may send the public name or the registered class name. `resolve_type!` maps both through the public-name catalog. A type uses its OpenAPI tags. A type with no tags uses its public name, so Workspace access actions sit under Workspace. Untagged types in the same Ruby namespace as a tagged gem type inherit that group. A host `ping` endpoint with no tag sits under Overview. A tool with no owner sits under `Other tools`. Each type's group intro is that type's `describe` payload: the type paragraph, the tools `describe` lists (generic tools scoped to that type, named typed tools, and registered endpoints), capability action names (with the creates/idempotency_key line when that action creates), parent rules, and relationships. Named tools with `tag_suffix: Settings` or `tag_suffix: Follows` stay in that suffix group and are left off that type intro's `Tool:` lines. Press Center Settings and Press Kit Settings use the grouped-tag intro: publishing and embed settings for a press center, and publishing, visibility, download, and embargo settings for a press kit. Generic tools use a `Tool:` line with the public type name and arguments from the tool schema. `list` includes `parent_id` only when the surface advertises it. A type that does not list `delete` in `describe` does not list `delete` on the docs page. A tag is shown only when a tool on that server carries it. Intro text does not keep a tag. The sidebar, the no-JS list, and `x-tagGroups` use that rule. An `x-tagGroups` group whose tags are all hidden is left out. Shared tags list each type's describe section, prefixed with the type name, unless one type's public name is the tag. Then only that type's section is shown, with no `Type:` line. Named live tools keep their registered `inputSchema`. A typed action tool's fields follow that type's API contract, so the same action can list different inputs per type. A gem may set `tag_suffix` on a named action's OpenAPI, once for every type or per type in the overlay. A CRUD docs entry may set `tag_suffix` the same way on that type's OpenAPI `create` or `update` hash. The sidebar tag is the type group, a space, and the suffix (`Video` and `Trash` become `Video Trash`; `Press Center` and `Styling` become `Press Center Styling`). Named CRUD tools keep the unsuffixed group as well. Alphabetical order keeps `Video` before `Video Trash`. `tag_suffix` is not copied onto the operation. Per-type schema components are not on this page. `TypeName` stays for tool input. Tools may advertise `outputSchema`. The page Overview is the initialize `instructions` for that API, with no grant. `x-mcp.instructions` is the same text.

The spec is `{mount}/openapi.json` behind the same `documentation_enabled` flag and `documentation_access` gate as the page. Without JavaScript, the page lists each tool name and title in that sidebar order and links to `{mount}/openapi.json`. `{mount}/fullscreen` is the same Redoc viewer without the host layout. Redoc loads from `{mount}/redoc.js` in this gem. Nothing is fetched from a CDN. Telemetry is off.

The page includes a small inline `type="module"` script that imports that local bundle. If the host sets a Content-Security-Policy, allow that script with a nonce (or `script-src` that covers it). Do not add a CDN `script-src` for Redoc.

JSON HTTP APIs stay on Scalar.

Guides for people connecting a client: [docs/introduction.md](docs/introduction.md), [docs/oauth.md](docs/oauth.md), [docs/cursor.md](docs/cursor.md), [docs/claude-code.md](docs/claude-code.md).

`bin/docs-mcp` writes `docs/example-app.openapi.json` from the dummy app's live public catalog. That file is labelled as the **example dummy app**. Do not serve it as product docs. Open `docs/example-app.html` next to it if you want a static Redoc view of that example.

## Dummy

`test/dummy` on port 3000. Sign in with `admin@admin.com` / `Password`. Seed MCP App is a public OauthClient. Studio Workspace starts Connected. Site name `Studio` comes from Site settings when Connect needs it. Seeds also write sample MCP usage logs for the last 4 weeks. Loading seeds again replaces that sample.

The dummy-only docs page at `/docs/mcp` can mint a real test token, probe MCP, and sample-POST the endpoint. It is not the product.

Dummy credentials (`test/dummy/config/credentials.yml.enc`) are encrypted with the shared RecordingStudio_* development master key. Set `RAILS_MASTER_KEY` or put that key in `test/dummy/config/master.key` (gitignored). Keep the encrypted file; do not generate a per-repo dummy key.

## Version

0.56.3
