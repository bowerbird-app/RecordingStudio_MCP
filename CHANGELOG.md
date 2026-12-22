# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.58.0] - 2026-12-22

### Added
- Failed MCP usage logs store `error_code`, `error_class`, a scrubbed `error_message`, and the named API `api_key`.
- Operations MCP can include `mcp_error_summary`, `mcp_failed_calls`, and `mcp_failing_subscriptions`. Those tools stay off the public server.
- Operations metric `mcp_calls.latency_by_tool` reports p95 and max tool duration from the last 24 hours of usage logs.

### Upgrade notes
- Bump to `0.58.0`. Previous version is `0.57.3`. Run `bin/rails generate recording_studio_mcp:migrations` and `bin/rails db:migrate`. Include the new names from `RecordingStudioMcp::McpCopy.tool_names` on the operations MCP server. See [UPGRADING.md](UPGRADING.md).

## [0.57.3] - 2026-12-18

### Fixed
- Write tools advertise `openWorldHint: true`. Read-only tools stay `openWorldHint: false`. Non-create writes (`update`, `delete`, DELETE, and mutating actions such as edit, reorder, remove, or trash) advertise `destructiveHint: true`. Create and add stay `destructiveHint: false`. `register_tool` accepts `destructive:` and `open_world:` to override either hint, including on endpoint tools and read-only tools.

### Upgrade notes
- Bump to `0.57.3`. Previous version is `0.57.2`. No MCP migration. Clients that treated every tool as closed-world, or every non-delete write as non-destructive, will see the new hints. Pass `destructive:` or `open_world:` on `register_tool` when a tool should differ. The hints do not authorize the call. See [UPGRADING.md](UPGRADING.md).

## [0.57.2] - 2026-12-14

### Fixed
- Endpoint tools whose HTTP method is GET or HEAD advertise `readOnlyHint: true` and `idempotentHint: true`. POST, PUT, PATCH, and DELETE stay writes. DELETE keeps `destructiveHint`. Index and show stay reads. The hint does not authorize the call. Every tool call still runs the same Accessible checks.

### Upgrade notes
- Bump to `0.57.2`. Previous version is `0.57.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.57.1] - 2026-12-11

### Fixed
- A webhook job that hits the per-subscription delivery cap keeps pending events on the window and stays scheduled. The follow-up job POSTs after `event_delivery_period` opens. Rate-capped events are not cleared.
- Events absorbed after a burst is claimed, including in the gap before the HTTP POST, stay on the window. `mark_posted!` reloads under the row lock, keeps those extras, and enqueues a follow-up POST. They are not dropped from `count` / `event_ids`.

### Upgrade notes
- Bump to `0.57.1`. Previous version is `0.57.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.57.0] - 2026-12-11

### Added
- MCP Events webhook delivery coalesces a burst of notices for the same subscription into one signed POST. `inbox.changed` payloads include `count` and the newest `event_ids`. `events/list` advertises those fields on `payloadSchema` (`required`: `changed`, `count`, `event_ids`). The wait is `config.event_coalesce_window` (default 2 seconds).
- A per-subscription delivery cap (`config.event_deliveries_per_subscription`, default 12 per `config.event_delivery_period`, default 1 minute). Excess jobs wait on `recording_studio_mcp_events` and are not dropped. `0` means no cap.
- A runtime delivery switch on a database row (`RecordingStudioMcp::EventDeliverySwitch.disable!` / `enable!`). Enqueue and POST both check it. Boot-time `config.events_enabled` still gates the feature. MCP admin shows Sending, Paused, or Off at boot.

### Fixed
- `events/subscribe` with `delivery.mode` other than `webhook` (including `poll`) returns JSON-RPC `-32602` that names the unsupported mode and that webhook is supported. That check runs before the signing secret, so a poll subscribe is not reported as an invalid secret.
- A delivery window marked `job_scheduled` with pending events and no live claim is recovered on the next event after the coalesce window if the job was never enqueued. A failed enqueue leaves `job_scheduled` false.
- A live webhook claim stays live longer than a full `CallbackHttp` POST (`open` + `write` + `read` timeouts, plus one timeout of margin). A slow POST is not treated as stale and re-POSTed.

### Upgrade notes
- Bump to `0.57.0`. Previous version is `0.56.3`. Run `bin/rails generate recording_studio_mcp:migrations` and `bin/rails db:migrate`. See [UPGRADING.md](UPGRADING.md).

## [0.56.3] - 2026-12-10

### Fixed
- Resource list params keep lookup input-contract keys (`recording_id` on `list_lists`) so membership fields such as `contains` and `editable` stay on the records. Unknown keys are still dropped.

### Upgrade notes
- Bump to `0.56.3`. Previous version is `0.56.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.56.2] - 2026-12-10

### Fixed
- Postgres bus `start!` runs only when `config.events_enabled` is on, unless `RECORDING_STUDIO_MCP_POSTGRES_BUS` forces it on (`1`) or off (`0`). Loading Notifications does not start the bus. GET and `subscriptions/listen` already return `405`, so a host with events off no longer holds a LISTEN socket.
- LISTEN uses a dedicated Postgres connection from the same database config. It does not check a connection out of the Active Record request pool. Connection params come from `ListenSocket.params_for`. A forked child drops an inherited listen socket without finishing it, so Puma preload cannot close the parent's backend.

### Upgrade notes
- Bump to `0.56.2`. Previous version is `0.56.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.56.1] - 2026-12-09

### Fixed
- GET and `subscriptions/listen` on `/recording_studio_mcp` and `/recording_studio_mcp/apis/operations` return `405` before a notification stream opens, whether or not `events_enabled` is set.

### Upgrade notes
- Bump to `0.56.1`. Previous version is `0.56.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.56.0] - 2026-12-09

### Changed
- Typed tool `inputSchema` and docs input fields use `RecordingStudioApi.lookup(...).input_contract_for(type)` when that returns a contract, and the static `input_contract` otherwise. Two types on the same action can list different fields. Gemspec floor for `recording_studio_api` is `>= 1.29.0, < 2.0`. Development lockfiles pin git tag `v1.29.0`.

### Upgrade notes
- Bump to `0.56.0`. Previous version is `0.55.0`. No MCP migration. Upgrade `recording_studio_api` to `>= 1.29.0`. Tool `inputSchema` may now differ per recordable type. See [UPGRADING.md](UPGRADING.md).

## [0.55.0] - 2026-12-08

### Added
- Built-in capability actions registered with `target: :public_published` resolve a published recording in another root through `RecordingStudioApi::HandlerGuard.resolve_target!`. The required role is still authorized on the caller's own workspace with `HandlerGuard.capability!`. The cross-root recording is read-only. Unflagged actions keep the grant's scoped lookup.
- MCP App widgets may call any tool from that grant's `tools/list` with `callServerTool`. That path uses the same OAuth grant, Accessible checks, `HandlerGuard`, `authorized_by` stripping, and usage-log rules as a model `tools/call`.

### Fixed
- Postgres bus `start!` waits until this process has issued `LISTEN`. `listening?` is true only after that, so fan-out does not `NOTIFY` before the local socket can receive it.

### Changed
- Gemspec floor for `recording_studio_api` is `>= 1.28.0, < 2.0`. Development lockfiles pin git tag `v1.28.0`.
- A missing parent on create uses the API sentence `We couldn't find that parent, or you don't have access to it.`, then still lists allowed parent types and the workspace id.
- A workspace-scoped operations token is rejected (`401`) on operations MCP and on the ops metrics endpoints. That follows recording_studio_api 1.26.0: a token is accepted only when its client's access point sits under a root of that API's `root_type`.

### Upgrade notes
- Bump to `0.55.0`. Previous version is `0.54.13`. No MCP migration. Upgrade `recording_studio_api` to `>= 1.28.0`. Opt in on the action with `target: :public_published` and register a public target check for that type and API. See [UPGRADING.md](UPGRADING.md).

## [0.54.13] - 2026-12-08

### Fixed
- Tools whose API or OpenAPI output schema is missing, or a bare `object` with no properties, advertise the registered `register_tool` `output:` phrase as `outputSchema.description`. That copy shows on the docs page and in `tools/list`. Endpoint tools use the same lookup as action tools, so a missing responses block no longer drops the output section when `output:` is set. Declared schemas with properties are unchanged. A tool with no `output:` and no schema still omits output, or still advertises `{ type: object }` for an action that already did.

### Upgrade notes
- Bump to `0.54.13`. Previous version is `0.54.12`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.12] - 2026-12-07

### Fixed
- Endpoint-backed MCP types no longer crash `ToolSurface.for` / `tools/list` with `undefined method 'public_name' for nil`. Public names for those types are the MCP `register_type` name (or that registration's `type`), not a recordable API registration. Recordable types still use `registration.public_name`. Hosts such as Notifications 0.26.0 (`Notification`, `NotificationPreference`) can list tools after boot.

### Upgrade notes
- Bump to `0.54.12`. Previous version is `0.54.11`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.11] - 2026-12-07

### Fixed
- Endpoint-backed MCP types (`register_tool` with `endpoint:` plus `register_type`) no longer need a recordable API registration. Hosts that ship those types, including Notifications 0.26.0 (`Notification`, `NotificationPreference`), failed boot with `MCP type Notification is not on API public`. Recordable types still require `register_recordable_type_api` on that named API, with the same error.

### Upgrade notes
- Bump to `0.54.11`. Previous version is `0.54.10`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.10] - 2026-12-07

### Changed
- Named grant and revoke tools on the connected root type (`grant_access_to_workspace` / `revoke_access_to_workspace`) leave `id` optional when the connection grant sits on that root. A missing `id` uses the connection workspace. A child id under that workspace resolves to the root. An explicit id that is not that root or a descendant is not found. Generic `capability_action` grant/revoke, list/update access, show/update/delete, and Folder-anchored grant/revoke still require `id`. The HTTP API is unchanged.
- A type-mismatch tool error on those named workspace grant/revoke tools says to use that item's `root_id`. Generic `capability_action` grant/revoke, and every other tool, still says `content_id`.

### Upgrade notes
- Bump to `0.54.10`. Previous version is `0.54.9`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.9] - 2026-12-07

### Fixed
- MCP tool errors (`isError: true`) no longer put extra keys such as `details` or `code` on `structuredContent`. Strict clients require `structuredContent` to match that tool's `outputSchema`. The friendly text stays on `content`. `structuredContent` is omitted on the error path.

### Changed
- The support-ticket sentence is skipped when the called tool name (or `register_tool` `name`) matches a support ticket. Title, description, and output are not used for that check.
- `ErrorText.with_support_ticket` adds a period when the original message has no ending punctuation (`id is required. Send a support ticket about this problem?`).
- Unknown tools return a short message and a closest-match suggestion from the caller's allowed tools (`Unknown tool publish_presskit. Did you mean publish_press_kit?`). There is no full allowed-tool list. A name with no close match is only `Unknown tool {name}.`

### Upgrade notes
- Bump to `0.54.9`. Previous version is `0.54.8`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.8] - 2026-12-07

### Fixed
- `inbox.changed` webhook delivery checks the connected person through Accessible. Subscribe, SSE, and a live grant still use `AccessGrant#authorized?` (role and `in_scope?`). A rebuilt job grant with no credential skips that grant check, which would follow the OAuth app owner.
- A skipped webhook delivery logs a reason and records `last_error` (and a failure, except TTL expiry, an already-inactive row, or a missing subscription). It does not return silently. Logs do not include callback secrets.
- A subscription past `expires_at` is marked `expired` instead of left `active`.

### Upgrade notes
- Bump to `0.54.8`. Previous version is `0.54.7`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.7] - 2026-12-06

### Fixed
- An endpoint-target `register_tool` advertises `name` in `tools/list` and OpenAPI `x-mcp.tools`. Hosts that `include_tools` that name can call it. Dispatch still looks up the named API endpoint by `endpoint:`. A tool whose `name` matches the endpoint id is unchanged.

### Upgrade notes
- Bump to `0.54.7`. Previous version is `0.54.6`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.6] - 2026-12-04

### Changed
- MCP tool errors (`isError: true`) end with `Send a support ticket about this problem?`. The sentence is appended once on the visible `content` text. A message that already ends with it is left as-is. `structuredContent` is unchanged unless it duplicated that text.

### Upgrade notes
- Bump to `0.54.6`. Previous version is `0.54.5`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.5] - 2026-12-04

### Changed
- Press Center type pages omit `Tool:` lines for named tools whose docs tag suffix is Follows (`follow_press_center`, `unfollow_press_center`, `list_press_center_followers`). Those tools stay in the sidebar under Press Center Follows. Settings omission is unchanged.

### Upgrade notes
- Bump to `0.54.5`. Previous version is `0.54.4`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.4] - 2026-12-04

### Changed
- Press Center and Press Kit type pages omit `Tool:` lines for named tools the sidebar already groups under Press Center Settings and Press Kit Settings. Those tools stay in the Settings groups. The Settings groups use the existing grouped-tag intro: "Publishing and embed settings for a press center." and "Publishing, visibility, download, and embargo settings for a press kit."

### Upgrade notes
- Bump to `0.54.4`. Previous version is `0.54.3`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.3] - 2026-12-04

### Added
- Connected clients can watch this account's inbox. Subscribe with `inbox://` on the listen stream, or `events/subscribe` to `inbox.changed` with no recording id. When Notifications is installed, MCP listens on Core `after_service` for Notify and FanOut. A newly stored inbox row (`inbox: true`) pushes `{changed: true}` to that recipient (`notification.recipient`, the same person as `access_grant.actor`). The push does not include title or body. Hosts without Notifications never subscribe. A client that is not listening and has no webhook subscription is not pushed.
- The engine registers `inbox changed` at boot. `events/list` includes `inbox.changed` when `config.events_enabled` is true. Authorization uses the same `access_grant.actor` as inbox tools, through Accessible, not the webhook `owner_principal_id`.

### Changed
- `recording.updated` still requires `recording_id`. Resource subscribe and recording saves are unchanged.

### Upgrade notes
- Bump to `0.54.3`. Previous version is `0.54.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.2] - 2026-12-03

### Added
- A named CRUD tool may set `tag_suffix` on that type's OpenAPI `create` or `update` hash. The sidebar tag is `<type group> <suffix>` (`Press Center` and `Styling` become `Press Center Styling`). The tool stays in the unsuffixed group as well. `tag_suffix` is not copied onto the operation.

### Changed
- When a sidebar tag matches one type's public name, the group intro is only that type, with no `Type:` prefix. Shared tags that are not a type public name still prefix each type.

### Upgrade notes
- Bump to `0.54.2`. Previous version is `0.54.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.1] - 2026-12-02

### Fixed
- Named capability tools advertise MCP Apps `_meta.ui.resourceUri` from the registered action (`edit_section` for `kit_section_edit`), not the advertised tool name. Unrenamed capability tools and named CRUD tools are unchanged.

### Upgrade notes
- Bump to `0.54.1`. Previous version is `0.54.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.54.0] - 2026-12-01

### Added
- Named CRUD tools (`show_press_kit`, create, update) advertise MCP Apps `_meta.ui.resourceUri` when the type registers per-operation `ui:` and that widget resolves. Lookup uses `RecordingStudioApi.ui_for` with `recordable_type`. Action and endpoint tools are unchanged.

### Changed
- Gemspec floor for `recording_studio_api` is `>= 1.25.0, < 2.0`. Development lockfiles pin git tag `v1.25.0`. Hosts that want widgets pin `recording_studio_mcp_ui` to tag `v0.10.0`.

### Upgrade notes
- Bump to `0.54.0`. Previous version is `0.53.1`. No MCP migration. Upgrade `recording_studio_api` to `>= 1.25.0`. See [UPGRADING.md](UPGRADING.md).

## [0.53.1] - 2026-11-30

### Changed
- Typeless named action tools on public and operations MCP docs use that action's OpenAPI tags: explicit `tags`, then `tag.group`, the same resolution as endpoint tools. Tags may come from the action `openapi` hash or from `openapi_for` for an enabled type. Untagged typeless named tools stay under Overview.

### Upgrade notes
- Bump to `0.53.1`. Previous version is `0.53.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.53.0] - 2026-11-30

### Added
- `config.usage_log_retention` sets how long raw MCP usage logs are kept. The default is 30 days, and RecordingStudioLogs registers that duration. A value that is not a positive duration raises at boot.

### Upgrade notes
- Bump to `0.53.0`. Previous version is `0.52.4`. No MCP migration. Hosts that omit `config.usage_log_retention` keep 30 days. Set a positive duration such as `90.days` to keep raw logs longer. `LogsRegistration::LOG_RETENTION` is gone. Pruning still runs only when the host schedules Logs `RetentionCleanupJob`. See [UPGRADING.md](UPGRADING.md).

## [0.52.4] - 2026-11-27

### Fixed
- Tests refuse a revoked OAuth token on `tools/call` with HTTP 401.
- Over-role `tools/call` coverage uses `access_grant.authorize!` instead of stubbing `HandlerGuard.resource!`.

### Upgrade notes
- Bump to `0.52.4`. Previous version is `0.52.3`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.52.3] - 2026-11-27

### Changed
- Timeseries `start` / `start_at` and `end` / `end_at` argument descriptions name the window instead of saying `Same as start.` or `Same as end.`

### Upgrade notes
- Bump to `0.52.3`. Previous version is `0.52.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.52.2] - 2026-11-26

### Changed
- `tools/list` includes every tool the server includes, for every grant role on that server. `include_tools` and the named API still set the server's surface. Authorization stays on `tools/call`.
- An over-role `tools/call` returns the Recording Studio API authorization message. A missing or out-of-scope id stays `Resource was not found in this API scope`.
- `notifications/tools/list_changed` fingerprints the named API and catalog generation. It no longer includes the grant role.
- Docs Overview is the initialize text. It no longer adds a view-only shorter-text line.

### Upgrade notes
- Bump to `0.52.2`. Previous version is `0.52.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.52.1] - 2026-11-26

### Fixed
- Operations `tools/call` builds `ToolSurface` once per request and collects the metric catalog once per surface. Classify-and-dispatch no longer rediscovers every operations metric resource for each listed metric tool.

### Upgrade notes
- Bump to `0.52.1`. Previous version is `0.52.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.52.0] - 2026-11-25

### Added
- `RecordingStudioMcp::McpCopy.tool_names` lists this gem's operations catalog metrics (`mcp_calls-*` and `mcp_subscriptions-failing`). Hosts include them with `include_tools(*RecordingStudioMcp::McpCopy.tool_names)`. Literal hyphenated names still work.

### Changed
- Those metric tools use MCP copy on `tools/list` (how an agent calls them). HTTP metrics keep plain titles and descriptions for API developers.

### Upgrade notes
- Bump to `0.52.0`. Previous version is `0.51.0`. No MCP migration. Tool names are unchanged. See [UPGRADING.md](UPGRADING.md).

## [0.51.0] - 2026-11-24

### Added
- Tools that take a file object advertise `_meta["openai/fileParams"]`. ChatGPT can send `download_url`, `file_id`, `mime_type`, and `file_name` on those fields. `url` and `data` stay as they are. The file field is optional unless the contract sets `required: true`.

### Upgrade notes
- Bump to `0.51.0`. Previous version is `0.50.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.50.1] - 2026-11-24

### Fixed
- A contract field description is used on `tools/list` when the catalog property and the copy overlay omit one. Copy wins, then the catalog, then the contract. A string, number, or boolean contract example fills `examples` when nothing else set it.
- Initialize instructions include one upload line when `tools/list` includes a tool whose schema has `url` and `data`. The line tells the client to call the create_upload tool with an https url, or with `data` (base64) plus `filename`, then pass the returned `signed_blob_id` to the set tool.

### Upgrade notes
- Bump to `0.50.1`. Previous version is `0.50.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.50.0] - 2026-11-24

### Changed (breaking)
- Action tools reject unknown top-level arguments. `inputSchema` sets `additionalProperties` to false on `tools/list` and the docs spec. The tool error names the unknown keys and lists the writable fields. `id`, `type`, `action`, `parent_id`, `params`, and `idempotency_key` stay allowed. Client `authorized_by` keys are still removed.

### Upgrade notes
- Bump to `0.50.0`. Previous version is `0.49.0`. No MCP migration. Clients that sent extra keys to capability actions, named action tools, or custom member handlers now get a tool error. See [UPGRADING.md](UPGRADING.md).

## [0.49.0] - 2026-11-24

### Fixed
- A blank `parent_id` is left for the API. The tool error names the type, for example `parent_id is required for PressKit`. `parent_id` descriptions name that type's allowed parents. The workspace sentence stays only when this connection's workspace is an allowed parent.
- A named or custom tool given an id of a different type in this grant and this API names that type and the tool to call. An id outside the grant stays `Resource was not found in this API scope`.

### Changed
- Initialize reports `tools.listChanged: true`. A live session that has already called `tools/list` or `tools/call` receives `notifications/tools/list_changed` on the next `tools/list` or `tools/call` when the named API, the grant's role, or the catalog generation changes. A tool call does not rebuild the tool list to check. The notice goes out on that process's listen stream, including `subscriptions/listen` on protocol `2026-07-28`. A client that is not listening does not receive it. A deploy drops in-memory sessions, so the notice does not cross a restart.

### Upgrade notes
- Bump to `0.49.0`. Previous version is `0.48.1`. No MCP migration. Reconnect after a deploy when the app ignores `notifications/tools/list_changed`. See [UPGRADING.md](UPGRADING.md).

## [0.48.1] - 2026-11-24

### Fixed
- Docs sidebar, no-JS list, and `x-tagGroups` share one rule. A tag is shown only when a tool on that server carries it. Intro text does not keep a tag. An `x-tagGroups` group whose tags are all hidden is left out.

### Upgrade notes
- Bump to `0.48.1`. Previous version is `0.48.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.48.0] - 2026-11-24

### Added
- MCP honors an API create whose catalog entry says `parent` is `server`. Those creates leave `parent_id` out of the input schema, `describe`, and the live docs page. Dispatch does not fill a default parent and does not send a caller `parent_id`.

### Upgrade notes
- Bump to `0.48.0`. Previous version is `0.47.1`. No MCP migration. Upgrade `recording_studio_api` to `>= 1.22.0`. Creates that do not opt in are unchanged. See [UPGRADING.md](UPGRADING.md).

## [0.47.1] - 2026-11-24

### Fixed
- Docs sidebar, no-JS list, and `x-tagGroups` share one rule. A tag with no tools and no intro text is left out. A tag with intro text and no tools stays. A tag group with no remaining tags is left out.
- Unknown capability actions list registered MCP tool names. A contract failure names the MCP tool. `describe` nesting no longer names `add_image`. A typeless action tool keeps the enum of types that enable it. Its description keeps the host text and adds `Enabled on` those types.
- A database deadlock, lock wait timeout, or lock-timeout cancel returns `Another change to this item is in progress. Try again.` The log line is the exception class only.
- An id in this grant that points at a different type on this API names that type and says to use the item's `content_id`. A type outside this API stays not found.

### Upgrade notes
- Bump to `0.47.1`. Previous version is `0.47.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.47.0] - 2026-11-23

### Added
- `read_skill` returns the text of a skill this connection can already see in `resources/list`. Unknown and hidden names return `Skill was not found`.
- `describe` includes `repeat_safe`, the create tools and creating actions that accept `idempotency_key`.
- Named create tools, and action tools whose action creates, accept an optional `idempotency_key`. The same key and the same input return the first result.

### Changed
- A blank `parent_id` on create uses the connection's workspace when that workspace is an allowed parent. `parent_id` is optional in that schema.
- A typeless action tool lists only types that enable the action. The tool is left out of `tools/list` when none do.
- `ActiveRecord::RecordNotFound` during `tools/call` is the tool error `Resource was not found in this API scope`. Other unexpected `tools/call` errors are a tool error `Internal error`. The log line is the exception class only.
- When create reports `Parent resource was not found in this API scope`, the tool error also lists the allowed parent types and, when the workspace is one of them, its id.
- `describe` copy says to call `read_skill` for a skill name.

### Upgrade notes
- Bump to `0.47.0`. Previous version is `0.46.0`. No MCP migration. Clients may omit `parent_id` when the workspace is an allowed parent. Send `idempotency_key` on named creates and creating actions when a retry must return the first result. Read skills with `read_skill`. See [UPGRADING.md](UPGRADING.md).

## [0.46.0] - 2026-11-23

### Added
- `RecordingStudioMcp::ToolName.type_singular_snake(type)` and `RecordingStudioMcp::ToolName.type_public_token(type)` are public. They return the API public name, demodulized (`PressKit` and `FeaturedIn::PressKit` are `press_kit` and `PressKit`). `RecordingStudioMcp.tool_name` and tool names are unchanged.

### Upgrade notes
- Bump to `0.46.0`. Previous version is `0.45.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.45.2] - 2026-11-23

### Fixed
- Tool results that return an array now wrap MCP `structuredContent` as `{ "records": [...] }`, matching `list`. Spec-compliant clients require an object. Hash results are unchanged. Text content matches `structuredContent`.
- Named capability-action tools registered without `type` now require `type` in `inputSchema` (same protocol path as `id`). Callers still pass the host type in args.
- `describe` lists a typeless capability-action tool under every registered type that enables that action (Attachable `create_upload`, `attach`, `import_attachment`).

### Upgrade notes
- Bump to `0.45.2`. Previous version is `0.45.1`. No MCP migration. Capability actions that returned a JSON array now return `{ "records": [...] }`. Typeless named action tools require `type` and appear on `describe` for each type that enables the action. See [UPGRADING.md](UPGRADING.md).

## [0.45.1] - 2026-11-21

### Fixed
- Named capability-action tools registered without `type` keep the API action `inputSchema` (contract fields plus `id`). Generic tree tools and typed named tools are unchanged.

### Upgrade notes
- Bump to `0.45.1`. Previous version is `0.45.0`. Leave `type` off `register_tool` for host-agnostic actions such as Attachable `create_upload`. `type: ""` is not needed. An unknown action name on that shape now raises at boot. See [UPGRADING.md](UPGRADING.md).

## [0.45.0] - 2026-11-21

### Changed (breaking)
- Updates now reject immutable fields with `<field> cannot be changed on update`. Create is unchanged. The dispatch allow-list matches the advertised update schema.

### Fixed
- Named `register_tool(operation:)` tools now advertise the same protocol fields as the generic tree tools. `show`, `update`, and `destroy` require `id`. `index` lists `q`, `limit`, `sort`, `order`, `filter`, `pagination_token`, and `parent_id` when the generic `list` tool does. A missing `id` on show, update, or destroy is the validation error `id is required`.

### Upgrade notes
- Bump to `0.45.0`. Previous version is `0.44.0`. Breaking: `update` rejects immutable fields. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- MCP clients that call named `show_*`, `update_*`, `delete_*`, or `list_*` tools should send `id` (required) and the same optional list fields as generic `list`.
- MCP clients that send an immutable field on `update` now get `<field> cannot be changed on update` instead of a silent ignore.

## [0.44.0] - 2026-11-20

### Changed
- Gems pick readable named MCP tool names, as much as possible in `verb_type` form (`show_press_kit`, `feature_press_kit`, `add_quote_section`). When `verb_type` does not fit, use any readable snake_case name. `RecordingStudioMcp.tool_name` is an optional helper for the `verb_type` form. Only duplicates raise. `PressKit--show` becomes `show_press_kit`. The helper's `list` form is plural (`list_press_kits`). An action that already ends with the type noun is not repeated. Trailing action words that match leading type words are not repeated (`add_quote` on `QuoteSection` is `add_quote_section`). Generic tree tools are unchanged.

### Upgrade notes
- Bump to `0.44.0`. Previous version is `0.43.5`. MCP clients must call the new tool names. See [UPGRADING.md](UPGRADING.md).
- Domain gems pick `name:`. Use `RecordingStudioMcp.tool_name(type, action)` when the `verb_type` form fits. The helper is optional. Only duplicates raise.

## [0.43.5] - 2026-11-20

### Fixed
- `describe`'s `tools/list` `outputSchema` types `parent` as object or null, matching a `null` parent in the payload.

### Changed
- Catalog describe payloads drop absent keys through one `reject_nils` helper. `Catalog#capability_actions_advertised?` is the check for whether `capability_action` is on that server.

### Upgrade notes
- Bump to `0.43.5`. Previous version is `0.43.4`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.43.4] - 2026-11-20

### Fixed
- Named `Type--create` / `Type--show` (and other `register_tool(operation:)` tools) resolve the registered class name through the public-name catalog. Generic `create` / `show` still accept only the public name.

### Upgrade notes
- Bump to `0.43.4`. Previous version is `0.43.3`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that register `Type--*` operation tools with the API class name (when that differs from the public name) can call those tools. Keep `type:` on `register_tool` as the class name.

## [0.43.3] - 2026-11-20

### Fixed
- `describe` and docs type fields keep a `parent` key when there are no parent rules (`null`). They still omit `capability_actions` when that server does not include `capability_action`.
- `describe`'s `tools/list` `outputSchema` omits `capability_actions` when that server does not include `capability_action`.
- Tool and initialize copy that lists what `describe` returns now shares one list.

### Upgrade notes
- Bump to `0.43.3`. Previous version is `0.43.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.43.2] - 2026-11-20

### Fixed
- Docs and `describe` advertise only tools from that named server's `include_tools` (plus `describe`, which is always on). When `capability_action` is not included, `describe` and type intros omit `capability_actions` and do not tell callers to use `capability_action` or generic `create` / `list` / `show`.
- `tools/call` for a name that is not on that server still returns an unknown-tool error and does not run the handler.

### Upgrade notes
- Bump to `0.43.2`. Previous version is `0.43.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that omit generic `create` / `list` / `show` / `capability_action` in favour of named `Type--*` tools will no longer see those names in docs, `describe`, or initialize copy for that server.

## [0.43.1] - 2026-11-20

### Changed
- MCP docs list exactly the live tools for that named API (`tools/list` with no grant). Docs no longer add `{type}--{action}` copies of capability actions. Those actions stay on `capability_action` and in `describe`.
- Named `Type--*` tools use that type's sidebar tag. Generic `list` / `show` / `create` / `update` / `delete` / `capability_action` / `describe` stay under Overview.
- Each type's group intro is that type's `describe` payload: paragraph, live tools for the type (including generic `create` when `describe` lists it, and named `Type--*` tools), capability action names (plus the creates/idempotency_key line when that action creates), parent rules, and relationships.

### Upgrade notes
- Bump to `0.43.1`. Previous version is `0.43.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Docs OpenAPI `x-mcp.tools` matches `Tools.definitions` for that named API. Capability actions without a `register_tool` entry are not sidebar tools.
- Hosts that read a type's group intro as a reconstructed `list` / `show` / `create` / `update` / `delete` list, or as docs-only `{type}--{action}` pages, should read the `describe` payload and the live named tools instead.

## [0.43.0] - 2026-11-20

### Changed
- `describe` for a type now returns allowed parents, writable fields (type, required, enum values), and available capability actions. `register_tool` and `register_type` keep the same keys; other gems copy that shape. Docs pages still list writable field names.
- Capability and endpoint input-contract failures name the field and include the contract rule or allowed values. Missing `create_upload` `byte_size` and `checksum` name those fields; `checksum` repeats that it is Base64 MD5.
- A `RecordingStudio::Denial` or `RecordingStudio::AuthorizationError` raised inside an action is a tool error (`isError`), not JSON-RPC `-32603`. Known billing denials use `RecordingStudioApi::BillingDenial.interpret`.

### Upgrade notes
- Bump to `0.43.0`. Previous version is `0.42.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Callers of `describe` must accept `parent`, `writable_fields` hashes, and `capability_actions`.
- Contract error text now includes the field name and rule. Match on those names, not only `Invalid input for action …`.

## [0.42.1] - 2026-11-20

### Fixed
- Named typed tools pass the catalog API into MCP UI lookup. `tools/list` and `initialize` no longer raise `ConfigurationError` when MCP UI is loaded.

### Upgrade notes
- Bump to `0.42.1`. Previous version is `0.42.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).

## [0.42.0] - 2026-11-20

### Changed
- Development and dummy Gemfiles pin Recording Studio `v7.8.0` (`~> 7.8`), Flatpack `v0.2.0` (`~> 0.2`), Accessible `v0.58.0` (`~> 0.58`), Admin `v2.20.0` (`~> 2.20`), Attachable `v0.34.0` (`~> 0.34`), Cache `v0.8.0` (`~> 0.8`), Icons `v0.5.0` (`~> 0.5`), Logs `v0.9.0` (`~> 0.9`), Metrics `v0.10.0` (`~> 0.10`), Moveable `v6.1.0` (`~> 6.1`), Oauth `v0.26.0` (`~> 0.26`), Site Settings `v0.7.0` (`~> 0.7`), and Trashable `v1.3.0` (`~> 1.3`, `require: false`). Dummy also pins Root Switchable `v0.17.0` (`~> 0.17`). API stays `v1.21.3` (`~> 1.21`). Gemspec floors are unchanged.

### Upgrade notes
- Bump to `0.42.0`. Previous version is `0.41.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts MUST run the Recording Studio 7.4, 7.5 and 7.7 migrations if they have not.
- flat_pack 0.2.0 is supported; hosts moving to 0.2 must remove the manual `flat_pack/heroicons` importmap pin and any `flat-pack--icon` controller registration.

## [0.41.1] - 2026-11-19

### Fixed
- Named `Type--action` tools take the registered class name from the tool registration when that name is a key in the public-name catalog. Generic `list` / `create` / `update` / `delete` / `capability_action` still reject class names and accept only the public name.
- Named action schemas include `id` when the action targets an existing recording, and they keep a contract `type` field instead of dropping it as the forced recordable type.
- Named action calls read contract fields from the root arguments. A root field wins when the same key is also in `params`. Generic `capability_action` still reads `params`.
- Generic and named `create` schemas mark `parent_id` required when the type is not a root. A missing value is refused by Recording Studio API on the builtin create path.
- Tool copy and initialize instructions tell callers to use `describe`. There is no docs tool.

### Upgrade notes
- Bump to `0.41.1`. Previous version is `0.41.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Generic tools still reject a class name for `type`. Named `{type}--{action}` tools keep working because the registration already holds the class name.
- Named action tools need `id`. Send action fields at the root. `params` still works. A root field overrides `params` on the same key.
- Child `create` calls without `parent_id` fail the schema or the Recording Studio API create check.

## [0.41.0] - 2026-11-19

### Fixed
- `include_tool` `title:` and `description:` apply to metric tools through the same BuiltTool host copy typed tools use. `tools/list` shows the override, or the metric default when none is given.
- Recordable metric tools use `MetricEntry#title`. A blank title falls back to the capitalized identifier.
- Boot raises when an included catalog metric is excluded by `catalog_metric_resources`. Runtime listing already omitted those tools.

### Upgrade notes
- Bump to `0.41.0`. Previous version is `0.40.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that include a catalog metric whose resource is not in `catalog_metric_resources` now fail at boot. Add the resource to the allowlist, or stop including that tool. A nil allowlist still includes every catalog metric.

## [0.40.2] - 2026-11-19

### Fixed
- Public MCP docs list a type/action once. When the host registers a named tool for that type and action, the `{type}--{action}` `x-mcp-docs-only` copy is left out. Type/actions with no named tool still get the docs-only entry.

### Upgrade notes
- Bump to `0.40.2`. Previous version is `0.40.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that counted both the named tool and the docs-only `{type}--{action}` copy should expect one entry.

## [0.40.1] - 2026-11-19

### Fixed
- README `register_skill` examples pass `name:` as a keyword, matching `RecordingStudioMcp::Registry::Skills#register_skill`.

### Upgrade notes
- Bump to `0.40.1`. Previous version is `0.40.0`. No MCP migration.

## [0.40.0] - 2026-11-19

### Changed
- Breaking: MCP tools are opt-in. Hosts register tools, types, and skills, then include them on `RecordingStudioMcp.register_server`. The old generic per-type auto-catalog is gone. `describe` stays on every server and lists only that server's types, tools, and skills.
- Dispatch uses `RecordingStudioApi.lookup` for the handler, input contract, output schema, sensitive flag, and API membership. Authorization stays in the API handler and Accessible.
- Create and update tool schemas start from `RecordingStudioApi::Services::DocumentationCatalog.attributes_schema_for`, which keeps descriptions, examples, `additionalProperties`, and nested shapes. Lookup supplies `required` and `allow_blank` (`minLength: 1`). Host overrides may change descriptions and examples only.
- Typed and generic create for the same type share that schema. Update fields stay optional.
- Requires `recording_studio_api` `>= 1.21.3`, `< 2.0`.

### Added
- `RecordingStudioMcp.register_tool`, `register_type`, `register_skill`, and `register_server` (`include_tools`, `include_tool`, `include_skills`). Generic tools `list`, `show`, `create`, `update`, `delete`, and `capability_action` remain includable. Per-tool `allow_sensitive: true` is allowed.
- Boot checks for unknown API names, sensitive tools without `allow_sensitive`, and overrides that change type or target.
- `rake recording_studio_mcp:audit` lists each server's tools and sensitive flags and fails on mismatches.

### Upgrade notes
- Bump to `0.40.0`. Previous version is `0.39.2`. This is a breaking MCP surface change. See [UPGRADING.md](UPGRADING.md).
- Hosts must upgrade `recording_studio_api` to `1.21.3` or later (`>= 1.21.3, < 2.0`). Development and dummy Gemfiles pin API `v1.21.3`.
- Register and include every tool the host wants advertised. API endpoints and metrics no longer appear automatically.

## [0.39.2] - 2026-11-18

### Fixed
- A capability action page shows one `Tool:` line, for that action. The idempotency sentence is included only when the action or its resource handler is flagged `creates: true`. Other actions leave it off.
- A type's allowed `list`, `show`, `create`, `update`, and `delete` lines appear once on that type's group intro. Only operations that type allows on the named API are listed. A type with those operations and no capability action still has the group.
- A sidebar group is left out when the tag has no tools and no core lines.

### Upgrade notes
- Bump to `0.39.2`. Previous version is `0.39.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that read core `Tool:` lines from an action page should read that type's group intro instead.

## [0.39.1] - 2026-11-18

### Fixed
- Initialize instructions say to send the same `idempotency_key` when retrying a create, or a write action flagged `creates: true`, with the same input. A different input for that key is an error.
- Docs sidebar: ping and the general tools sit under Overview. There is no Core group and no Tools group. Overview is first. Other tools stays last.
- A capability action page ends with a `Tool:` line for that action and for each general operation the type allows. There is no separate page per operation. A type with no capability action has no sidebar page. A page only lists operations that type allows on that named API.
- The docs Overview is the full initialize text, plus one line: a view-only connection gets the same text minus the Make changes part. `x-mcp.instructions` stays the initialize text.

### Changed
- The 0.39.0 replay entry now passes `RecordingStudioApi::IdempotencyStore.fingerprint` for the method, path, and effective input. The same key with a different input returns a tool error, code `idempotency_key_reused`, message `Idempotency key already used with different parameters`. `idempotency_key` and a stripped `authorized_by` are left out of the fingerprint. A stored result with no fingerprint still replays. The fingerprint is not written to usage logs. A custom create with a different body is that mismatch error.
- Requires `recording_studio_api` `>= 1.19.0`, `< 2.0`.

### Upgrade notes
- Bump to `0.39.1`. Previous version is `0.39.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts must upgrade `recording_studio_api` to `1.19.0` or later (`>= 1.19.0, < 2.0`). Development and dummy Gemfiles pin API `v1.19.0`.
- Hosts that quote the instructions text, or that linked people to a Core group or a per-operation docs page, should check those clients and pages.

## [0.39.0] - 2026-11-18

### Changed
- `capability_action` replays through `RecordingStudioApi::Idempotency.replay` when the action or its resource handler is flagged `creates: true`. The same key and the same input return the first result and create one record. A new key runs the action again. The same key with different input is refused. A blank key runs the action. An action that is not flagged ignores the key.
- A custom `create` handler replays through that same API entry. The first response is returned when the body differs.
- Requires `recording_studio_api` `>= 1.18.0`, `< 2.0` and `recording_studio_admin` `>= 2.19.0`, `< 3.0`.

### Upgrade notes
- Bump to `0.39.0`. Previous version is `0.38.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts need Recording Studio `>= 7.7.0`, Accessible `>= 0.50.0`, and Admin `>= 2.19.0`. `recording_studio_api` 1.18.0 requires those floors and refuses an older Admin. Add `config/recording_studio_api.yml` if it is missing. A missing file raises at boot.
- A repeated key on a different action or record runs that call. It is not an error. Flag `creates: true` on actions that must replay. The same key with different input on a flagged action is refused.

## [0.38.0] - 2026-11-18

### Changed
- Initialize `instructions` are short lines under plain headings: Sign in, Find your tools, Walk your records, Make changes, and Guides. Live updates, Metrics, and the named-route line are included only when that surface has them.
- The docs Overview is that same text for the page's API. The page has no grant. A callable `instructions_suffix` receives `nil` there and is shown under Guides.
- The named-route line is only for a surface with no tree tools. It calls those tools named route tools: one tool per named route, and path parameters are arguments.
- The docs sidebar no longer has a Core group. Tags are alphabetical, and `Other tools` stays last. `list`, `show`, `create`, `update`, `delete`, `capability_action`, and `describe` are not sidebar entries. A host `ping` endpoint with no tag sits under `Other tools`. The no-JS fallback uses that same order and shows the Overview.
- Each general operation a type allows gets a docs page, in the same shape as a capability action page. The page ends with a `Tool:` line that names that tool, the public type name, and the arguments from the tool schema. `list` names `parent_id` only when the surface advertises it, and names the parent when the type allows exactly one. These pages are reference pages, not protocol tools.

### Upgrade notes
- Bump to `0.38.0`. Previous version is `0.37.4`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts that match the old instruction wording, or that expect a Core group in the docs sidebar, should check their clients and docs.

## [0.37.4] - 2026-11-18

### Fixed
- `capability_action` accepts an optional top-level `idempotency_key`. The `Idempotency-Key` header counts too. A key inside `params` is removed before the action input contract, and it counts when the top-level argument and the header are absent. The same key on the same action, type, and record returns the first result. The same key on a different action, type, or record is an error. A read action ignores the key. The stored result is kept per named API and client.
- `describe` says nested items such as attachments and locations are managed through the parent type's actions (for example `add_image`), not as their own types.

### Upgrade notes
- Bump to `0.37.4`. Previous version is `0.37.3`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Send `idempotency_key` on `capability_action`, or send the `Idempotency-Key` header. Do not rely on a second call creating another row.

## [0.37.3] - 2026-11-18

### Fixed
- A second `create` with the same `idempotency_key` argument, or the same `Idempotency-Key` header, returns the first record. A custom create handler uses the API idempotency store too, so the second call does not create another row.
- An unregistered `type` or `recordable_type` that contains `::` shows its last segment. `RecordingStudioAttachable::Attachment` shows `Attachment`. `RecordingStudio::Location::Location` shows `Location`. Registered public names stay as they are. Any other unregistered string stays as the API sent it.

### Upgrade notes
- Bump to `0.37.3`. Previous version is `0.37.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Clients that read a full class name from an unregistered nested `type` or `recordable_type` now get the last segment. Callers still send the registered public name. A short name that is not registered is an unknown type error.

## [0.37.2] - 2026-11-18

### Fixed
- Tool results use the registered public type name for `type` and `recordable_type`, including `records` rows, nested records, and capability action results. An unregistered type string stays as the API sent it. An untitled resource name is the public name, a space, and the recording id.
- `describe` keeps nested field schema (`properties`, `items`, `additionalProperties`, `required`, `examples`) on writable fields. Create and update input schemas include that schema on the fields they list.
- The MCP docs page lists tool names and titles inside `<noscript>`, in the same tag order as the sidebar, and links to `{mount}/openapi.json`. The documentation gate is unchanged.

### Upgrade notes
- Bump to `0.37.2`. Previous version is `0.37.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Clients that read full class names from tool results should read the public name. Untitled resource names change from the generated class label to the public name and the recording id.

## [0.37.1] - 2026-11-18

### Changed
- A saved recording checks live SSE listeners once per access grant. Grants that have already built a scope share that check when the whole prime-time snapshot matches, including the parent recording, role, and owner. A grant that has not built its scope is checked on its own. A trashed or revoked snapshot is refused and is not reused. The next save checks again.
- Webhook access is checked in `DeliverEventWebhookJob`, not on the save request. The request enqueues the subscription id, the recording id, and the event id. The job loads the subscription and the grant again, runs the Accessible scope, builds the JSON body, and only then posts. A missing subscription, a revoked grant, or a trashed grant is not delivered. A retried job posts again with the same webhook-id and checks access again.

### Upgrade notes
- Bump to `0.37.1`. Previous version is `0.37.0`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Drain the `recording_studio_mcp_events` queue before upgrading. Jobs queued by `0.37.0` pass a `body` and are not performed.

## [0.37.0] - 2026-11-17

### Changed
- `resources/list` pages accessible recordings by `id`, ascending. The page size is 100. Set `config.resources_page_size` to change it. A page with more recordings includes `nextCursor`. The last page leaves it out.
- The cursor is opaque. A malformed cursor is JSON-RPC `-32602`, and the error does not include the cursor. Each page applies the grant's accessible scope again, so a cursor cannot reveal a recording outside the grant. Recordables are loaded for that page.
- Skill resources and MCP UI widgets stay on `resources/list`, on the first page. `resources/read` and `resources/templates/list` are unchanged.

### Upgrade notes
- Bump to `0.37.0`. Previous version is `0.36.5`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Clients that read `resources/list` must follow `nextCursor` until a page omits it. A cursor from this version is not a recording id.
- On Accessible 0.47, every root `resources/list` page re-runs the stored-root mismatch probe, about 86 ms, and every subtree page runs the full descendant walk. Accessible 0.49 removes both. That update comes with the ecosystem dependency sweep. This release does not change the Accessible pin.

## [0.36.5] - 2026-11-17

### Fixed
- A capability action that returns a recording serializes it with that call's access grant. Fields that depend on the grant are in the write result.
- The `create` input schema lists each creatable type's required fields. `type` stays the only top-level required argument. Each type's required fields are an `allOf` branch whose `if` matches `type` and whose `then` lists those fields.
- `describe` and the docs page use a per-type action summary and description when `openapi_for` sets them. Otherwise they use the shared action copy.

### Upgrade notes
- Bump to `0.36.5`. Previous version is `0.36.4`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Tool names and `tools/list` are unchanged.

## [0.36.4] - 2026-11-17

### Fixed
- The docs sidebar lists Core first, then every other tag in alphabetical order. `Other tools` is last. `Press Kit` stays before `Press Kit List Section`.
- The Recording resource is not in the docs sidebar. `resources/list` and `resources/read` are unchanged.
- Untagged tools use their recordable type's group. A type with no tags uses its public name, so Workspace access actions sit under Workspace. A host `ping` endpoint sits under Core. A tool with no owner sits under `Other tools`.
- A capability action title is the per-type OpenAPI title, then the action's own title, then `<singular type> - <humanized action>`.
- A capability action may set `tag_suffix` on its OpenAPI, once for every type or per type. The sidebar tag is `<type group> <suffix>` (`Video` and `Trash` become `Video Trash`). `tag_suffix` is not copied onto the operation.

### Upgrade notes
- Bump to `0.36.4`. Previous version is `0.36.3`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Docs tags named `Endpoints`, `Tools`, or `Resources` are no longer fallback groups. Tool names and `tools/list` are unchanged.

## [0.36.3] - 2026-11-17

### Fixed
- Capability action docs and `describe` use a gem OpenAPI title as written. `Add podcast` stays `Add podcast`. A blank title still falls back to `<singular type> - <humanized action>`, such as `File - Create Upload`.

### Upgrade notes
- Bump to `0.36.3`. Previous version is `0.36.2`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Gems that relied on MCP prefixing the type onto a short title now get that title verbatim. Include the type in the OpenAPI title, or leave the title blank for the fallback.

## [0.36.2] - 2026-11-17

### Changed
- Runtime requires `recording_studio_api` `>= 1.6.0, < 2.0`. Development and dummy Gemfiles pin API `v1.6.0`. API 1.6 needs Recording Studio `>= 7.6.0` and Accessible `>= 0.46.0`, so those Gemfiles pin Recording Studio `v7.6.0` and Accessible `v0.47.0`. The dummy copies API's api client `owner_type` and `owner_id` columns.
- MCP reads `registration.public_name`. A blank `public_name:` is the class name without its namespace, because API stores that string. A full class name is still rejected. Callers send the public name. MCP matches that name itself and does not call `recordable_type_for_public_name`.

### Removed
- MCP no longer shows full class names, or logs a warning, when two types share a public name. API 1.6 raises `ConfigurationError` at boot when one named API has that clash.

### Upgrade notes
- Bump to `0.36.2`. Previous version is `0.36.1`. No MCP migration. See [UPGRADING.md](UPGRADING.md).
- Hosts need API `>= 1.6.0, < 2.0`. Install Recording Studio `>= 7.6.0, < 8.0` and Accessible `>= 0.46.0, < 2.0` with it.

## [0.36.1] - 2026-11-17

### Fixed
- `list` `sort` says it accepts a sortable field from `describe`. `created_at` is always allowed and is the default. `order` sets the direction. `describe` returns `sortable_fields` (`created_at` plus the type's registered sortable attributes).
- An endpoint path parameter with no description uses the registered resource or the endpoint name, for example `The conversation id.` A lookup error is logged with the endpoint and parameter. The docs page still renders.
- Capability action docs name the singular type with no article, such as `Runs on User records.` The public name is in parentheses only when it differs, such as `Runs on Image records (Images).`

### Upgrade notes
- Bump to `0.36.1`. Previous version is `0.36.0`. No MCP migration. `describe` gains `sortable_fields`.

## [0.36.0] - 2026-11-17

### Breaking
- MCP no longer accepts a full class name as `type`. `RecordingStudioPresskits::PressKit` returns the unknown-type error. That error lists the allowed public names. Callers must send `PressKit`.
- A resource name is not a second alias. It resolves only when it is the public name. `press_kits` does not select `PressKit`.

### Changed
- MCP shows recordable types by a short public name. Type enums, `describe`, docs tool names, docs tags, allowed-type errors, and resource reads use that name. `RecordingStudioPresskits::PressKit` shows as `PressKit`, so a docs action is `PressKit--set_embargo`. `capability_action` accepts `type: PressKit`. Public and operations APIs keep separate maps.
- When a registration responds to `public_name` and the value is present, that value is the public name. Otherwise MCP uses the demodulized class name. The API pin is unchanged. `public_name:` on `register_recordable_type_api` is not released yet.
- Two types on the same named API that share a public name show and accept their full class names. MCP logs that the gem should set `public_name`. The shared short name still returns the ambiguous-type error.

### Upgrade notes
- Bump to `0.36.0`. Previous version is `0.35.0`. No migration. See [UPGRADING.md](UPGRADING.md).
- Callers must switch `type` to the public name. Full class names are rejected.

## [0.35.0] - 2026-11-16

### Security
- Custom resource handlers, custom capability actions, and registered endpoints run `RecordingStudioApi::HandlerGuard` before the handler. An id outside the grant, the wrong type, a trashed record, a blank id, and a role that is too low all return `Resource was not found in this API scope`. The handler is not called. The guard's own message is not forwarded. A capability input contract runs only after that guard allows the call, so invalid params cannot reveal that the recording exists. Custom create still passes `parent_recording` nil; the handler scopes `parent_id`. `include_trashed` still returns a trashed recording when the role is allowed.

### Changed
- Runtime requires `recording_studio_api` `>= 1.2.0, < 2.0`.
- Development and dummy Gemfiles pin API `v1.2.0`. Other addon pins are unchanged.

### Upgrade notes
- Bump to `0.35.0`. Previous version is `0.34.1`. Hosts need API 1.2.0 or newer, below 2.
- Custom `show`, `update`, and `delete` handlers, custom capability actions, and id-scoped endpoints no longer receive `recording: nil` for an id the grant cannot use. `owns_scoping` on a read and `scope_id: false` still pass `recording: nil`. Built-in tree tools and built-in capability actions are unchanged. See [UPGRADING.md](UPGRADING.md).

## [0.34.1] - 2026-11-16

### Changed
- Runtime allows `recording_studio_api` `>= 0.24.0, < 2.0`, so a host can install API 1.x with Oauth `0.24`. Oauth stays `>= 0.22.0, < 1.0`. Recording Studio stays `>= 7.0, < 8.0`.
- Development and dummy Gemfiles pin Recording Studio `v7.1.0`, API `v1.1.0`, Oauth `v0.24.0`, and Attachable `v0.31.0`. Other addon pins are unchanged.

### Upgrade notes
- Bump to `0.34.1`. Previous version is `0.34.0`. No MCP migration. Auth, token, and access behavior are unchanged.
- Hosts that stay on API `0.24` can stay there. Hosts that want Oauth `0.24` install API `>= 1.0, < 2.0` and Recording Studio `>= 7.1, < 8.0`. Attachable `0.31` needs API `>= 1.1, < 2.0`. On API `0.26` and later, an endpoint path that captures `:id` or `:recording_id` needs `recordable_type:` or `scope_id: false`. See [UPGRADING.md](UPGRADING.md).

## [0.34.0] - 2026-11-15

### Changed
- Runtime requires `recording_studio` `>= 7.0, < 8.0`, `recording_studio_oauth` `>= 0.22.0, < 1.0`, `recording_studio_api` `>= 0.24.0, < 1.0`, `recording_studio_logs` `>= 0.8.0, < 1.0`, `recording_studio_metrics` `>= 0.9.0, < 1.0`, and `recording_studio_admin` `>= 2.16.0, < 3.0`.
- Development and dummy Gemfiles pin Recording Studio `v7.0.0`, Oauth `v0.22.0`, API `v0.24.0`, Logs `v0.8.0`, Metrics `v0.9.0`, Admin `v2.16.0`, Accessible `v0.44.0`, Root Switchable `v0.16.0` (dummy), Site Settings `v0.6.0`, Attachable `v0.28.0`, Moveable `v5.0.0`, Trashable `v0.17.0`, Cache `v0.6.3`, Flatpack `v0.1.376`, and Icons `v0.2.1`. Dummy lockfile uses Puma `8.1.0` and `msgpack` `>= 1.8.7`.
- The dummy copies Recording Studio's `recording_studio_events.root_recording_id` migration and API's request-log arrival columns. Seeds and tests that create a root call `create_root_recording!`. Lookups stay on `root_recording_for`. The kept admin root is `RecordingStudioAccessible.admin_root_resolver`. Admin `access_recording_resolver` returns that root.

### Upgrade notes
- Bump to `0.34.0`. Previous version is `0.33.3`. No MCP migration.
- Hosts need Recording Studio 7.0 or newer, below 8. `root_recording_for` only finds a root. Create one with `create_root_recording!(recordable, actor:)`. Run the events `root_recording_id` migration. Replace Trashable `kept_sql` with `Recording.kept`. Admin 2.16 uses `access_recording_resolver`. See [UPGRADING.md](UPGRADING.md).

## [0.33.3] - 2026-11-15

### Changed
- Allow recording_studio < 8.0 (core 7 phase 1)

### Upgrade notes
- Bump to `0.33.3`. Previous version is `0.33.2`. No MCP migration.
- Hosts may install `recording_studio` `>= 6.0, < 8.0`. The lower bound stays `6.0`. Development and dummy Gemfiles stay on core 6.

## [0.33.2] - 2026-11-13

### Changed
- Runtime requires `recording_studio` `~> 6.0`, `recording_studio_admin` `>= 2.0, < 3.0`, and `recording_studio_api` `>= 0.17.0, < 1.0`. Logs (`>= 0.7.0, < 1.0`), metrics (`>= 0.3.0, < 1.0`), and Oauth (`~> 0.10`) stay on their `0.x` lines. Development and dummy Gemfiles still pin API tag `v0.22.1`.

### Upgrade notes
- Bump to `0.33.2`. Previous version is `0.33.1`. No MCP migration.
- Hosts may install API `0.23` and later `0.x` releases. Stay below API `1.0`, Admin `3.0`, and Recording Studio `7.0`.

## [0.33.1] - 2026-11-13

### Changed
- Runtime requires `recording_studio_api` `>= 0.17, < 0.23`. Development and dummy Gemfiles pin API tag `v0.22.1` (`f145a46b`). Those Gemfiles temporarily pin Oauth branch `cursor/allow-api-0-22-7efb` because every released Oauth tag still caps API below `0.22`.
- A path parameter's OpenAPI `description` is the MCP tool argument description. API 0.22 copies that description onto `openapi_path_parameters`. A path parameter with no description still uses `Path parameter <name>.`

### Upgrade notes
- Bump to `0.33.1`. Previous version is `0.33.0`. No MCP migration.
- Pin API `>= 0.17, < 0.23` (git tag `v0.22.1`). Released Oauth tags still cap API below `0.22`, so a host cannot install API `0.22.x` until Oauth allows `< 0.23`. Replace the temporary Oauth branch pin with that tag when it exists.
- Path parameter descriptions passed in `openapi.parameters` (`in: "path"`) now show on MCP tool arguments.



### Changed
- MCP docs and `describe` show capability action titles type first
  (`File - Create Upload`, `Podcast - Add`). A gem OpenAPI title that
  already contains ` - ` is used as is. A short title is prefixed with
  the singular type label. Otherwise the humanized action name is
  prefixed. Duplicate-title insertion is gone.
- Action tool pages show the gem OpenAPI description under the summary
  when that field is set.

### Upgrade notes
- Bump to `0.33.0`. Previous version is `0.32.0`. No MCP protocol
  migration. Docs and `describe` titles change. Protocol tools, routes,
  and action behaviour are unchanged.

## [0.32.0] - 2026-11-12

### Changed
- `describe` includes each capability action's registered OpenAPI `title` and
  `summary`, plus `description` when set. Blank keys are omitted. The type's
  registered OpenAPI description is on the describe payload when present.
- MCP docs drop per-type schema components and their SCHEMA sidebar entries.
  Action tool pages show the type description after `Runs on a <type>`. That
  text is the sidebar tag description when types that share the tag have one
  unique description. Conflicting descriptions leave the tag undescribed.
  `TypeName`, API, describe, and tool input schemas stay.

### Upgrade notes
- Bump to `0.32.0`. Previous version is `0.31.2`. No MCP protocol migration.
  Clients that parse `describe` may see new keys (`title`, `summary`,
  `description` on actions, `description` on the type). Docs no longer list
  type SCHEMA pages.

## [0.31.2] - 2026-11-12

### Fixed
- MCP docs convert a capability action's RS_API params definition into a JSON
  Schema `inputSchema` (properties, required, enums, `additionalProperties`
  false when `reject_unknown` is true, `minLength` 1 when `allow_blank` is
  false) by reusing `EndpointSchema.build`. Action pages show a real input
  example and no longer dump the raw params JSON in the description.
- Action tools whose type has no OpenAPI tags inherit the sidebar group from
  other types in the same Ruby namespace, so gem types such as
  `RecordingStudioPresskits::Files` sit under Press Kit instead of the generic
  Tools list. Type SCHEMA tags are unchanged, so ungrouped types stay off the
  schema sidebar.
- Duplicate action titles in the same sidebar group insert the type's human
  label after the verb (`Create Press Kit Upload`). An action OpenAPI `title`
  is used when the owning gem sets one.
- Action tool pages keep `Runs on a <type>` and drop the type's allowed
  operations and writable fields. Type schema pages still list those.

### Upgrade notes
- Bump to `0.31.2`. Previous version is `0.31.1`. No MCP migration. Docs-only.

## [0.31.1] - 2026-11-11

### Fixed
- MCP maps `RecordingStudio::ActorRequired` and `RecordingStudio::InvalidParent` to tool errors (`isError`) instead of JSON-RPC `-32603`. Actor and parent failures keep `error.message`. Tool errors that already respond to `details` (API `InvalidActionInputError`, including parent input) copy that payload onto `structuredContent.details`. Other `StandardError`s still become `-32603`.

### Upgrade notes
- Bump to `0.31.1`. Previous version is `0.31.0`. No MCP migration. Clients that treated a missing actor or a disallowed parent as a protocol internal now see `isError` tool results. Read `structuredContent.details` when present for field names such as `parent_id`.

## [0.31.0] - 2026-11-11

### Changed
- MCP docs list each enabled capability action as its own Redoc tool entry
  (not a SCHEMA) under the type's existing tag. The title is the humanized
  action name. The page opens with the type's core label, then the type class,
  operations, writable fields, the existing `Tool: capability_action` line, and
  the input contract. The action's registered OpenAPI summary is included when
  present. Types with those actions stay in `components.schemas` and keep
  working in the API and MCP. Child and section types (those whose registered
  parent is another non-root recordable) omit `x-tags` so Redoc does not also
  list them as SCHEMA entries. The hide check is `any?` over allowed parents, so
  a type allowed under both a root and a nested parent also loses its sidebar
  schema entry. Top-level types keep their schema sidebar entry and still get
  the action tool entries. Those action tools set `x-mcp-docs-only` and use the
  action's input contract as `inputSchema` when one is present (`{type: object}`
  otherwise). `tools/list` is unchanged.

### Upgrade notes
- Bump to `0.31.0`. Previous version is `0.30.3`. No MCP migration. Docs-only.
  Sidebar capability actions are extra `x-mcp.tools[]` entries named
  `{type}--{action}` with `x-mcp-docs-only: true`. They are documentation, not
  protocol tools. A type allowed under both a root and a nested parent omits
  its SCHEMA sidebar entry, same as a nested-only type.

## [0.30.3] - 2026-11-11

### Changed
- MCP docs type schemas use the core recordable `label` as the Redoc title
  (class name when no label is registered). The schema component key stays the
  class name. The description starts with the type's registered OpenAPI
  description when present, then `Type: \`ClassName\``, allowed operations,
  writable fields, and one short entry per capability action. A single note
  under that list says those actions run through `capability_action`.
- Type sidebar tags use the same OpenAPI `tags` as endpoint tools. Types no
  longer sit under a Types fallback, and they no longer use Scalar
  `openapi.tag.group` as a sidebar name. When a type has a tag group, MCP
  reuses explicit `tags` from endpoints that share that group.

### Upgrade notes
- Bump to `0.30.3`. Previous version is `0.30.2`. No MCP migration. Docs-only.

## [0.30.2] - 2026-11-11

### Fixed
- MCP maps `ActiveRecord::RecordInvalid` (validation messages) and `RecordingStudio::AuthorizationError` (`Not authorized`) to tool errors (`isError`). HTTP Recording Studio API still returns 500 for `RecordingStudio::AuthorizationError`; MCP maps that write-gate denial so it is not a JSON-RPC internal. Builtin create converts `RecordingStudio::InvalidParent` to `InvalidActionInputError` in Recording Studio API, which MCP already maps. Other `StandardError`s stay JSON-RPC `-32603`.
- `describe` and allowed-action lists union the type's explicit `capability_actions` with `RecordingStudioApi.capability_actions_for`, so auto-enabled Accessible actions (`list_access`, `grant_access`, `update_access`, `revoke_access`) match dispatch.
- Endpoint `input_contract` failures include `contract_result.errors` in the tool message (for example `Unknown parameters: foo`).

### Upgrade notes
- Bump to `0.30.2`. Previous version is `0.30.1`. No MCP migration. Clients that treated those domain failures as protocol internals now see `isError` tool results. `describe` may list Accessible access actions that dispatch already allowed. Runtime API is `>= 0.17, < 0.22`. Development and dummy Gemfiles pin API `v0.21.0`, Oauth `v0.21.5`, Moveable `v4.1.0`, and Icons `v0.2.0`. API `write_actor` is `AccessGrant#actor`; delegated OAuth writes may record the Accessible grant actor and set the OAuth client as impersonator.

## [0.30.1] - 2026-11-11

### Changed
- MCP docs place each registered type, and its capability actions, under their
  API tag group (`openapi: { tag: { group: ... } }`). Types with no tag stay
  under Types. Tags still appear once. There is no default `x-tagGroups`.
- Each capability action docs entry notes that it is a capability action: call
  it through the `capability_action` tool with the type and action name.
  `describe` lists it at runtime.

### Upgrade notes
- Bump to `0.30.1`. Previous version is `0.30.0`. No MCP migration. Docs-only.
  Sidebar type entries may move from Types to their API tag group.

## [0.30.0] - 2026-11-11

### Changed
- MCP docs no longer wrap tool tags in Redoc `x-tagGroups` (`Core`,
  `Endpoints`, `Metrics`, `Types`). Each tag is a top-level sidebar section and
  appears once. The `tags` list and descriptions are unchanged. Tag order
  follows `x-mcp.tools[]` plus Types. A host
  that sets `tag_groups` on the docs page still gets those groups.

### Upgrade notes
- Bump to `0.30.0`. No MCP migration. The docs sidebar no longer groups tags
  under Core / Endpoints / Metrics / Types. Tool `tags` on `x-mcp.tools[]` are
  the same. If you relied on default `x-tagGroups`, drop that or set
  `tag_groups` on the documentation page.

## [0.29.0] - 2026-11-11

### Added
- MCP docs group tools in the Redoc sidebar. Each docs `x-mcp.tools[]` entry has
  `tags`. Tags stay out of the protocol `tools/list` payload. Tree tools use
  `Core`. Endpoint tools reuse `RecordingStudioApi` `openapi[:tags]` (default
  `Endpoints`). Metric tools named `<group>-<metric>` use a humanized prefix
  (`ai_runs` → `AI Runs`). The spec emits matching top-level `tags` and
  `x-tagGroups` (`Core`, `Endpoints`, `Metrics`, `Types`).
- Type schemas list allowed operations, writable fields, and enabled capability
  actions with input contracts from `describe`, so Public docs show PressKit
  actions without a `describe` call.
- Tree, metric, and (when present) endpoint tools advertise optional MCP
  `outputSchema` on `tools/list` and in the docs entry. Endpoint `outputSchema`
  is a 2xx `application/json` object schema only.
- The mounted docs overview (`info.description`) is human Markdown with sections
  that match the page's tool surface. Agent `instructions` stay on `x-mcp.instructions`.

### Upgrade notes
- Bump to `0.29.0`. No MCP migration. `outputSchema` is an optional MCP Tool
  field on `tools/list`. Docs `tags` are optional and additive. Docs consumers
  that treated `info.description` as initialize instructions should read
  `x-mcp.instructions` instead. Endpoint tools only get `outputSchema` when the
  endpoint's registered `openapi` already carries a 2xx `application/json`
  object schema. `register_endpoint` has no dedicated response-schema argument;
  that stays an API gem decision.

## [0.28.0] - 2026-11-10

### Added
- Mounted MCP docs include a **Full width** control in `recording_studio_page_nav_right`, matching Scalar. `{mount}/fullscreen` renders Redoc on a bare HTML page with no host layout. Same `documentation_enabled` flag and `documentation_access` gate as `show`.

### Changed
- The hosted docs page uses the Scalar wrapper (`mx-auto flex w-full max-w-6xl flex-col gap-6`) with a title and subtitle. Redoc markup lives in a shared partial.

### Upgrade notes
- Bump to `0.28.0`. No MCP migration. Existing `recording_studio_mcp_docs_for` mounts pick up `{mount}/fullscreen`. No host route change.

## [0.27.0] - 2026-11-10

### Added
- `list` advertises `parent_id` when `config.list_parent_id_types` names a type
  that allows index on this named API. Builtin API index does not filter by
  `parent_id`. Hosts that run Presskits or Support set the config.
- Initialize tree instructions explain that records nest by `parent_id`, that
  `root_id` is the workspace (not the parent record), and that `describe` shows
  allowed children and actions. When `list` advertises `parent_id`, they also
  say to walk down with `list` then `show`.
- `describe` includes `output_keys`, extra `fields`, `relationships`, and
  `allowed_children` from the named API resource registry.
- Hosts and gems may set `config.describe_payload` to a callable that receives
  the default describe hash plus `type:`, `registration:`, and `access_grant:`,
  and returns a replacement hash.

### Changed
- `resolve_type!` accepts an unambiguous short type label (the demodulized name
  list envelopes return, such as `PressKit`) in addition to the full constant
  and the resource name. An ambiguous short label returns an error that lists
  the matching full type names.

### Upgrade notes
- Bump to `0.27.0`. No MCP migration. `list` includes `parent_id` only for
  types listed in `config.list_parent_id_types` that also allow index. Short
  type labels work on tree tools. To extend `describe` per type, set
  `describe_payload` in MCP config. Return a hash. Unknown return values keep
  the default payload.

## [0.26.1] - 2026-11-10

### Changed
- OpenAPI type schemas keep writable fields on `properties` only. The
  `x-mcp-writable-fields` copy is gone.
- `Documentation::Openapi.servers` and stringify are private.
- The Redoc vendor host scan flags `http://` as well as `https://` and
  `wss://`. `localhost:4318` stays allowlisted.

### Upgrade notes
- Bump to `0.26.1`. No MCP migration. Spec consumers should read writable
  fields from each type schema's `properties`.


## [0.26.0] - 2026-11-10

### Added
- `Documentation.openapi(api:)` builds an OpenAPI 3.1 document with Redoc's
  `x-mcp` extension from the live named-API catalog.
- `{mount}/openapi.json` and `{mount}/redoc.js` (plus attribution logos) sit
  behind the same `documentation_access` gate as the mounted docs page.

### Changed
- Live MCP docs render with vendored Redoc CE 3.1.0 (MIT). The mounted page
  points Redoc at the live spec. Telemetry is off. Assets are local.
- Removed the Sourcey site, snapshot, and `npx sourcey` docs tooling. Guides
  live under `docs/`. `bin/docs-mcp` exports the dummy app's live spec as an
  example dummy app document. Refresh Redoc with `bin/vendor-redoc 3.1.0`.

### Upgrade notes
- Bump to `0.26.0`. No MCP migration. Keep `recording_studio_mcp_docs_for` and
  `documentation_access`. The page is Redoc pointing at `{mount}/openapi.json`
  and `{mount}/redoc.js`. Hosts that set a CSP need a nonce (or `script-src`)
  for the inline module script on that page. Stop using `docs/mcp` Sourcey
  output.

## [0.25.0] - 2026-11-09

### Added
- Host-mountable live MCP docs. `recording_studio_mcp_docs_for` draws a gem-owned
  page that renders the host catalog for a named API (instructions, tools and
  input schemas, the type enum, `describe` output per type, and `recording://{id}`).
  Access is `documentation_access` (`:public`, `:authenticated`, or a callable
  `|controller:, actor:, api:|`). Every mounted MCP docs route shares that one
  gate and `documentation_enabled`. Once the host allows the request, the page
  shows the full named API tool list, the same as Scalar docs. The gem does not
  filter to `tools/list` per grant and does not add Accessible, Pundit, or a
  second admin. Dummy mounts public and operations docs under
  `/admin/public-api/mcp-docs` and `/admin/operations-api/mcp-docs`.

### Changed
- The Sourcey site under `docs/mcp` stays as the example dummy snapshot. It is
  not the host catalog.

### Upgrade notes
- Bump to `0.25.0`. No MCP migration. Mount live docs with
  `recording_studio_mcp_docs_for` and set `documentation_enabled` plus
  `documentation_access`. featured_in can reuse the same Admin-root callable it
  uses for Scalar. Do not serve the Sourcey snapshot as the product docs.

## [0.24.2] - 2026-11-09

### Added
- Generated MCP reference docs under `docs/mcp` (Sourcey + mcp-parser). The snapshot
  covers this gem's built-in tools only. Host-registered tools stay off the gem
  snapshot. JSON HTTP APIs stay on Scalar. Sourcey is AGPL-3.0 and mcp-parser is
  MIT; both are docs-only `devDependencies` in `docs/mcp/package.json`.

### Upgrade notes
- Bump to `0.24.2`. No MCP migration. No new public API. Docs and tooling only.
  Refresh the snapshot with `bin/docs-mcp`. Do not add Sourcey to a host Gemfile.

## [0.24.1] - 2026-11-05

### Changed
- Dummy `config.authorize_write` allows a write when an actor is present, matching
  Recording Studio 6.5.0 fail-closed writes. Dummy seeds and write tests pass an actor.

### Upgrade notes
- Bump to `0.24.1`. No MCP migration. No new public API. This gem's library still does
  not write through core. Hosts on Recording Studio 6.5.0 need `config.authorize_write`
  and an actor (argument or `config.actor`). Dummy already sets both.

## [0.24.0] - 2026-11-05

### Changed
- Development and dummy Gemfiles pin Recording Studio `v6.3.0`, Flatpack `v0.1.341`, Accessible `v0.24.1`, Admin `v2.5.1`, API `v0.17.1`, Trashable `v0.12.2`, Metrics `v0.7.2`, Oauth `v0.21.0`, Cache `v0.6.2`, Logs `v0.7.3`, Site Settings `v0.5.2`, Attachable `v0.22.0`, and Root Switchable `v0.11.5` (dummy). Runtime still requires Recording Studio `>= 6.1.0` and API `>= 0.17, < 0.18`. Runtime Admin is `>= 2.0`. API `0.18.x` stays out: Oauth `v0.21.0` still caps API below `0.18`.
- Development and dummy lockfiles use Rails `8.1.4.1`. Root lock also uses `bcrypt >= 3.1.22`, `devise >= 5.0.4`, and Puma `8.0.2`.
- Unexpected JSON-RPC failures return a generic internal error. The exception stays in the server log.
- Removed leftover `MIGRATION_NOTES.md` and the dummy `gem_template` credentials assertion.

### Upgrade notes
- Bump to `0.24.0`. No MCP migration.
- Pin Oauth `v0.21.0` and follow its Accessible and Admin notes. Keep API on `>= 0.17, < 0.18` (git tag `v0.17.1`) until Oauth allows `0.18.x`.
- Pin Recording Studio `v6.3.0` in development (runtime floor stays `>= 6.1.0`), Accessible `v0.24.1`, Cache `v0.6.2`, Admin `v2.5.1`, Trashable `v0.12.2`, Metrics `v0.7.2`, Logs `v0.7.3`, Site Settings `v0.5.2`, Attachable `v0.22.0`, Flatpack `v0.1.341`, and dummy Root Switchable `v0.11.5`.
- Hosts on Rails `8.1.4` should move to `8.1.4.1`.

## [0.23.2] - 2026-11-02

### Changed
- Dummy no longer tracks dumped login HTML or an empty makeup-artist keep file.
- Development and dummy lockfiles use `rack` `3.2.8`.

### Upgrade notes
- Bump to `0.23.2`. No MCP migration. No new public API.

## [0.23.1] - 2026-10-27

### Changed
- Runtime requires `recording_studio` `>= 6.1.0` and `recording_studio_api` `>= 0.17, < 0.18`.
- Development and dummy Gemfiles pin Recording Studio `v6.1.0`, Flatpack `v0.1.320`, Accessible `v0.22.1`, Admin `v2.5.1`, API `v0.17.1`, Trashable `v0.12.0`, Metrics `v0.7.0`, Oauth `v0.19.1`, Cache `v0.6.0`, Logs `v0.7.1`, Site Settings `v0.5.2`, Attachable `v0.22.0`, and Root Switchable `v0.11.0` (dummy). Dummy Root Switchable `config.layout` is `"flat_pack_sidebar"`. Dummy copies Oauth `plugin_key`, drops Attachable Library/Placement types, and no longer includes `UsesDefaultLayout`.

### Upgrade notes
- Bump to `0.23.1`. No MCP migration. Hosts need Recording Studio `6.1.0` or later. 4.2 is no longer supported. Run Oauth's `plugin_key` migration when pinning Oauth `v0.19.1`.
- Pin API `>= 0.17, < 0.18` (git tag `v0.17.1`), Oauth `v0.19.1`, Accessible `v0.22.1`, Cache `v0.6.0`, Admin `v2.5.1`, Trashable `v0.12.0`, Metrics `v0.7.0`, Logs `v0.7.1`, Site Settings `v0.5.2`, Attachable `v0.22.0`, and Flatpack `v0.1.320`.

## [0.23.0] - 2026-10-23

### Changed
- Development and dummy Gemfiles pin Logs `v0.7.0` and Metrics `v0.6.1`. Runtime ranges are `recording_studio_logs >= 0.7.0, < 1.0` and `recording_studio_metrics >= 0.3.0, < 1.0`. API stays `>= 0.16, < 0.17`.
- MCP UI is optional and is not a gemspec dependency. Hosts that want widgets pin `recording_studio_mcp_ui` to tag `v0.4.1`.
- Endpoint file inputs keep the `x-mcp-file-params` JSON Schema shape and no longer set `_meta["openai/fileParams"]`. ChatGPT clients that read `_meta["openai/fileParams"]` no longer get those file fields.
- `mcp_calls.*` metrics register on `UsageDailyMetric` through public `RecordingStudioMetrics.register`, with `api_authorize` from `RecordingStudioMcp::Api::Access`. RecordingStudioLogs `mcp/usage_daily` fills that existing table (`period_column :metric_date`, group by method and name, `call_count`, `failed_count`, `rate_limited_count`). Homemade nightly rake and `MaintainUsageJob` are gone. Raw usage logs keep 30-day Logs retention. Each usage log has stored generated `failed_count` and `rate_limited_count` (`1` or `0` from `failed` / `rate_limited`) so Logs can `SUM` those flags on Postgres. Those columns exist only because Logs cannot yet do conditional or boolean-cast sums; drop them once it can. Daily counts rebuild off-request through Logs `AggregatePeriodJob` (`count: :async`).
- Recordable and catalog metric tools share one `MetricTools::Tool` type, one skip logger, and one dispatcher execute path. `CatalogMetricTools` and `RecordableMetricTools` are gone. Skip warnings use one `skipped metric` prefix.
- `Connection#enqueue_updated` is gone. Use `try_enqueue_updated`.
- JSON-RPC lives in `Protocol`. Tree, endpoint, and metric calls live in `Dispatcher`.

### Upgrade notes
- Bump to `0.23.0`. Run MCP migrations. `AddFailedAndRateLimitedCountsToMcpUsageLogs` adds stored generated `failed_count` and `rate_limited_count` on `recording_studio_mcp_usage_logs` only. It does not alter `recording_studio_mcp_usage_daily_metrics` (those columns already exist). Rollback drops the log columns, not daily rows.
- Run Logs migrations (`recording_studio_logs_aggregation_runs` and `recording_studio_logs_maintenance_runs`). Stop scheduling `rake recording_studio_mcp:maintain_usage`. Schedule Logs `AggregationJob` (`aggregate_due!`) and `ReconciliationJob`. An ActiveJob backend must process the `:default` queue (`AggregatePeriodJob` is enqueued per insert). Run `RecordingStudioLogs.backfill!("mcp/usage_daily", from: 29.days.ago.to_date, to: Date.current)` once (it is not recurring). Existing daily rows are host-time-zone days; new aggregation writes UTC days. Raw usage logs are pruned only if the host schedules Logs `RetentionCleanupJob`. Do not drop `recording_studio_mcp_usage_daily_metrics`.
- Pin Logs `>= 0.7.0, < 1.0` (development tag `v0.7.0`) and Metrics `v0.6.1`. Hosts that want widgets pin MCP UI `v0.4.1`.
- After boot, MCP still writes `RecordingStudioOauth.configuration.mcp_mount_path`. Set MCP's mount if the engine is not at `/recording_studio_mcp`. Do not change Oauth for this.
- ChatGPT file inputs that depended on `_meta["openai/fileParams"]` need the `x-mcp-file-params` JSON Schema fields instead.

## [0.22.0] - 2026-10-22

### Added
- An OAuth MCP tool call that writes through `record!`, `revise`, or `log_event!` stores `authorized_by_type` and `authorized_by_id` on that event when the event actor is the OAuth client. Those are the class and raw id of the token's `OauthAuthorization#manager_actor`. Client-supplied copies of those keys are replaced. The event actor stays the OAuth client. `Current.actor` and the impersonator stay unset. A client-credentials call does not add the keys, and client-sent copies are removed on that client's writes. The stamp clears when the tool call ends.
- Runtime requires `recording_studio_api` `>= 0.16, < 0.17`. MCP passes the sign-in `authorized_by` into `AccessGrant` and does not add context constructor keywords. The development lockfile pins API tag `v0.16.0` and Oauth tag `v0.15.1`.

### Upgrade notes
- Bump to `0.22.0`. No migration.
- Hosts that read event metadata will see `authorized_by_type` and `authorized_by_id` on OAuth MCP writes that go through `record!` and whose actor is the OAuth client. The id is the record id. The actor is still the OAuth client.
- Client-credentials writes do not get those keys. Client-sent `authorized_by_*` keys are removed on that client's writes. API `create` does not record an event. API `delete` hard-deletes the recording. RecordingStudio_api v0.16.0's `delete_metadata` builds authorized_by metadata, and `Destroy` does not call it, so a delete still has no event row.
- Hosts need RecordingStudio_api `>= 0.16, < 0.17` and Oauth `v0.15.1` or later.
- Runtime `recording_studio_logs` stays `>= 0.5.0, < 1.0` and `recording_studio_metrics` stays `>= 0.3.0, < 1.0`, as in 0.21.1.

## [0.21.1] - 2026-10-22

### Changed
- Runtime dependency `recording_studio_logs` is `>= 0.5.0, < 1.0` (CI tested with 0.5.0).
- Runtime dependency `recording_studio_metrics` is `>= 0.3.0, < 1.0` (CI tested with 0.5.0).
- No code change.

### Upgrade notes
- Bump to `0.21.1`. No migration.

## [0.21.0] - 2026-10-20

### Added
- RecordingStudioLogs `>= 0.5.0, < 0.6` registration for MCP usage logs
  (`partition_interval: nil`, UUID primary key, `retention: :indefinite`,
  no root column). Registration does not call `aggregate` and does not
  create summary tables. Recording Studio Metrics still owns `mcp_calls.*`
  on `recording_studio_mcp_usage_daily_metrics`.

### Changed
- Nightly `rake recording_studio_mcp:maintain_usage` still rebuilds the
  legacy daily metrics for yesterday and today, then prunes raw logs older
  than 30 days. Logs `RetentionCleanupJob` does not clean this table.
  Do not schedule Logs partition jobs for it.

### Upgrade notes
- Bump to `0.21.0`. No MCP summary migration.
- Pin `recording_studio_logs` to `>= 0.5.0, < 0.6` (development and dummy
  already pin GitHub tag `v0.5.0`).
- Do not set a Logs aggregation for MCP usage, and do not add
  `config.logs_summaries_enabled`.

## [0.20.2] - 2026-10-20

### Changed
- Runtime dependency `recording_studio_api` is `>= 0.11.0, < 0.15`. Development and dummy Gemfiles pin API `v0.14.1`.
- Runtime dependency `recording_studio_metrics` is `>= 0.3.0, < 0.6`. Development and dummy Gemfiles pin Metrics `v0.5.0`.
- Development and dummy Gemfiles pin Oauth `v0.13.1` so API `< 0.15` resolves.
- Development and dummy Gemfiles pin Logs `v0.5.0` because API 0.14.x depends on `recording_studio_logs`.

### Upgrade notes
- Bump to `0.20.2`. No migration.
- Pin `recording_studio_api` to `>= 0.11.0, < 0.15` and `recording_studio_metrics` to `>= 0.3.0, < 0.6`. Hosts that want API 0.14.x should pin Oauth `v0.13.1` or later and Logs `v0.5.0`.
- Recordable metric tool results omit `filters` when the host runs API 0.11.2 or later. The key was always `{}`.

## [0.20.1] - 2026-10-20

### Fixed
- MCP admin puts Failing subscriptions on its own compact row at the top. Ops MCP, Failed tools, and Usage stay in the card grid below.

### Upgrade notes
- Bump to `0.20.1`. No migration.

## [0.20.0] - 2026-10-19

### Added
- MCP admin shows failing event subscriptions and failed tool calls from `RecordingStudioMetrics`. Failing subscriptions opens a table of active, unexpired subscriptions with `failure_count > 0`. Failed tools opens Usage with Failed and Method filters. Usage can filter by status, failed, and method. It does not group failures by tool.

### Changed
- Usage keeps date range, group by, and status on the screen. Failed and method stay in the filter modal.

### Upgrade notes
- Bump to `0.20.0`. No migration.

## [0.19.0] - 2026-10-16

### Changed
- Endpoint tool descriptions use OpenAPI `description`, then `summary`, then a sentence from the tool title and the HTTP route. They no longer append a raw `GET users` fragment when human text exists.
- `capability_action` and `describe` use the same list. An action appears when it is registered on the named API, listed on the type, and the grant's role can run it. `describe` no longer hides a listed action just because the recordable mixin check failed.

### Fixed
- README and 0.15 notes said a grant with no access row sees `describe` only. Tree tools hide. `describe` stays. Endpoint tools still list.
- CHANGELOG compare for `0.10.0` pointed at `v0.9.2`. The previous documented release is `0.9.1`.

### Upgrade notes
- Bump to `0.19.0`. No migration.
- Clients that relied on a raw `GET path` suffix in an endpoint description should read the OpenAPI description or summary instead.
- Hosts that listed `capability_actions` without registering the action lose the `capability_action` tool until the action exists on that named API.
- `users_create` and `users_update` still expose no body fields until Recording Studio Users adds an `input_contract` (or OpenAPI query parameters) on those endpoints. MCP does not invent those fields.

## [0.18.0] - 2026-10-15

### Added
- `mcp_calls.failed_by_tool`: failed `tools/call` requests by tool, from the daily usage rollups.
- `mcp_subscriptions.failing`: active, unexpired event subscriptions with `failure_count > 0`.

### Upgrade notes
- Bump to `0.18.0`. No migration.

## [0.17.0] - 2026-10-15

### Added
- One read-only MCP tool per metric exposed on the named API. The call runs `RecordingStudioMetrics::Api::ExecuteHandler`. Listing uses `RecordingStudioMetrics::Api::DiscoveryHandler` for the current grant.
- `config.catalog_metric_resources` limits those tools to named resources. Unset means every exposed metric. `operations_metrics_index` and `operations_metrics_show` stay endpoint tools.

### Changed
- Runtime dependency `recording_studio_metrics` is `>= 0.3.0, < 0.4`.

### Fixed
- A metric `api_authorize` that raises is skipped. `tools/list` still returns the other metrics, and the warning does not include the exception text.
- Period alias descriptions say `Same as start.` and `Same as end.`, matching the HTTP parameters.
- A metric tool whose name collides with an endpoint or another tool is skipped and logged. `tools/list` still succeeds. An allowlisted metric that is not registered is skipped the same way.

### Upgrade notes
- Bump to `0.17.0`. No migration.
- Pin `recording_studio_metrics` to `>= 0.3.0, < 0.4`.
- Set `config.catalog_metric_resources` when the named API should not advertise every exposed metric.

## [0.16.0] - 2026-10-15

### Added
- One read-only MCP tool per recordable metric allowlisted with `metrics:` on `register_recordable_type_api`. The call runs `RecordingStudioApi::Services::ResourceMetrics::Show`.
- Tool names replace the metric identifier's single dot with a hyphen. The result must match `[a-z][a-z0-9_]*-[a-z][a-z0-9_]*` and be at most 64 characters. A name that does not match is skipped and logged. The rest of `tools/list` still returns.
- The tool is advertised only when that type enables index and the access grant can view its scope.
- `start` and `start_at` are accepted as aliases of `from` when the metric has `from`. `end` and `end_at` are accepted as aliases of `to` when the metric has `to`. A plain count does not take a window. Timeseries `interval` and `group_by` keep the catalog enum.

| Metric identifier | MCP tool |
| --- | --- |
| `folders.total` | `folders-total` |
| `folders.created_over_time` | `folders-created_over_time` |
| `metric_samples.total` | `metric_samples-total` |

- List filters are a `filter` object of attribute names. An unknown filter key returns the API error `Unknown filters: ...`. When any of these tools is advertised, initialize adds one sentence about that `filter` object.

### Changed
- Runtime dependency `recording_studio_api` is `>= 0.11.0, < 0.12`.

### Upgrade notes
- Bump to `0.16.0`. No migration.
- Pin `recording_studio_api` to `>= 0.11.0, < 0.12`.
- Pin `recording_studio_oauth` to `v0.12.2` or later.
- Hosts opt in with `metrics:` on the recordable registration. Site-usage `operations_metrics_index` and `operations_metrics_show` stay endpoint tools.

## [0.15.0] - 2026-10-15

### Changed
- Tree tools in `tools/list` follow the union of registered operations on that named API, then the access grant role.
  `list` needs `index` (`:view`), `show` needs `show` (`:view`), `create` needs `create` (`:edit`),
  `update` needs `update` (`:edit`), `delete` needs `destroy` (`:edit`), and `capability_action` appears
  when a type has a capability action that role can run. A delegated token returns 401 `invalid_token`
  when its Access row is deleted or its access recording is trashed. A client-credentials token whose
  Access row is deleted, while the access recording is still there, still authenticates. Its role is nil,
  so tree reads and writes are hidden and `describe` stays. Endpoint tools still list.
  A voided authorization returns 401 `invalid_token`.
  `describe` stays whenever the API has recordable types. Initialize instructions mention only
  those advertised tools. Each tool's `type` enum is the types that allow that operation.
  `tools/call` returns `-32602` for non-object params or arguments. Non-object filters, nested filter
  values, and non-numeric limits return a tool error.
- Endpoint names that are not one MCP tool token, and names that collide with a tree tool, are skipped.
  `tools/list` still succeeds.

### Removed
- The fixed tree tool list that always advertised `create`, `update`, and `capability_action`.

### Upgrade notes
- Bump to `0.15.0`. No migration and no configuration change.
- MCP clients on a named API that only registers `index`/`show` no longer see `create`, `update`,
  or `capability_action` in `tools/list`. Calls to a missing tool still return an unknown-tool error.
  Calls to an advertised tool for a type that does not enable that operation still return the
  existing unsupported-operation error.
- A view grant no longer sees edit tools. A delegated token returns 401 `invalid_token` when its Access row is deleted or its access recording is trashed. A client-credentials token whose Access row is deleted, while the access recording is still there, still authenticates. Its role is nil, so tree reads and writes are hidden and `describe` stays. Endpoint tools still list. A voided authorization returns 401 `invalid_token`.
  `operations: []` still advertises `delete` because the API expands a blank list to all five operations.
  On the public API, `operations: nil` does the same. On a named API, `operations: nil` follows `default_access`.
- Endpoint names that are not a single tool token, or that match a tree tool, are omitted. A registered
  `ping` endpoint is unchanged.

## [0.14.4] - 2026-10-14

### Changed
- Allow `recording_studio_api` `>= 0.6.11, < 0.11` so hosts can run API 0.10.0.
  Development and dummy Gemfiles pin API `v0.10.0` and Oauth `v0.12.1`.

## [0.14.3] - 2026-10-14

### Changed
- Allow `recording_studio_api` `>= 0.6.11, < 0.10` so hosts can run API 0.9.0.
  Development and dummy Gemfiles pin API `v0.9.0` and Oauth `v0.11.1`.

## [0.14.2] - 2026-10-14

### Changed
- Runtime dependency `recording_studio_api` widened to `>= 0.6.11, < 0.9` so hosts can use API `0.8.0` (list `total_count`, metrics aliases). The development Gemfiles pin API tag `v0.8.0` and Oauth tag `v0.10.5` (Oauth 0.10.5 also allows API `< 0.9`). With API 0.8, `start` wins over `from` instead of returning a conflict error; the MCP metrics test now expects that.

### Notes
- The `v0.14.1` tag points at the Accessible `v0.18.0` bump (#45), whose `VERSION` still read `0.14.0`; this API range change ships as `0.14.2`.

### Upgrade notes
- Bump to `0.14.2`. No migration and no configuration change.

## [0.14.0] - 2026-10-14

### Added
- Opt-in file inputs for endpoint tools. An endpoint lists top-level fields in `openapi` under `x-mcp-file-params` (names, or name => `{ nullable:, required:, description: }`). Each one gets the ChatGPT file object schema (`download_url` and `file_id` required, `mime_type` and `file_name` optional; `["object", "null"]` when nullable), and the tool advertises `_meta["openai/fileParams"]`.
- `RecordingStudioMcp::FileParams`.

### Changed
- Endpoint tool `_meta` is merged, so `ui.resourceUri` and `openai/fileParams` can appear together.

### Upgrade notes
- Bump to `0.14.0`. No migration. Endpoints that do not declare `x-mcp-file-params` are unchanged.

## [0.13.1] - 2026-10-13

Allow Recording Studio API 0.7 alongside 0.6.11+.

### Changed
- Runtime dependency `recording_studio_api` from `~> 0.6, >= 0.6.11` to `>= 0.6.11, < 0.8` (GitHub tag `v0.7.0`).
- Runtime dependency `recording_studio_metrics` from `~> 0.3` to `~> 0.2, >= 0.2.2` (API 0.7 needs metrics `>= 0.2.2`; `~> 0.2` still allows Metrics `0.3.x`). Dev pins stay on Metrics `v0.3.0`.
- Pin `recording_studio_oauth` to git tag `v0.10.1` (API constraint widened to `< 0.8`).

### Upgrade notes
- Bump to `0.13.1`. No migration.
- Pin `recording_studio_api` to git tag `v0.7.0` (or keep `>= 0.6.11` and `< 0.8`).
- Pin `recording_studio_oauth` to git tag `v0.10.1` when using API 0.7.
- Keep Metrics at `v0.3.0` (or any `>= 0.2.2` in the `0.2`/`0.3` line).


## [0.13.0] - 2026-10-13

Endpoint tools advertise OpenAPI query parameters, so MCP clients can send Metrics date ranges and grouping.

### Added
- `EndpointSchema` adds each OpenAPI `in: query` parameter of a registered endpoint to the tool `inputSchema` under the same name, with its schema and description. Query `required` flags carry over. Contract fields and path tokens still win on a name collision.
- With Recording Studio Metrics `0.3.0`, `operations_metrics_show` advertises `filters`, `interval`, `start`, `from`, `end`, `to`, `group_by`, and `timezone`, and `operations_metrics_index` advertises `filters` (`filters.resource`). Arguments pass through unchanged to the Metrics handlers. Metrics errors (`InvalidDateRange`, `InvalidGroupBy`, `InvalidFilter`, unknown metric) come back as MCP tool errors.

### Changed
- Runtime dependency `recording_studio_metrics` `~> 0.3` (GitHub tag `v0.3.0`).

### Upgrade notes
- Bump to `0.13.0`. No migration.
- Pin `recording_studio_metrics` at tag `v0.3.0`.

## [0.12.1] - 2026-10-12

Postgres LISTEN bus no longer starts during rake, console, or runner, and shuts down cleanly before connection teardown.

### Fixed
- `PostgresBus` skips auto-start in Rake tasks (including `db:migrate`), `rails console`, and `rails runner`. Runner detection uses `defined?(Rails::Command::RunnerCommand)` (railties loads that class before `boot_application!`; `ARGV` no longer contains `"runner"` by then). Server and worker processes still start as before. Set `RECORDING_STUDIO_MCP_POSTGRES_BUS=1` to force start, or `0` to force off.
- `PostgresBus.stop!` signals the LISTEN loop, wakes it, and joins with a timeout. If the join times out, the listen connection is left for process exit (not released while the thread may still use it). `at_exit` is pid-guarded so forked children (e.g. Solid Queue) do not stop the parent's bus.
- `wait_for_notify` uses a timeout. `IOError`, `PG::Error`, and `ActiveRecord::ActiveRecordError` are logged and reconnect indefinitely with backoff capped at 5s until `stop!`. Attempt counters reset only after a successful wait; warnings are rate-limited. `release_listen_connection` skips `UNLISTEN` on a dead connection so rake exit cannot race into a segfault.

### Upgrade notes
- Bump to `0.12.1`. No migration.
- Hosts that need the bus inside console, runner, or a Rake task must set `RECORDING_STUDIO_MCP_POSTGRES_BUS=1`.


## [0.12.0] - 2026-10-09


Site-wide MCP usage metrics register with Recording Studio Metrics for the
operations API.

### Added
- `RecordingStudioMcp::Metrics.register!` registers `:mcp_calls` on the
  existing `UsageDailyMetric` table (`blast_radius: :site`). Metrics:
  `mcp_calls.over_time` (sum of `call_count` by `metric_date`),
  `mcp_calls.failed_over_time` (sum of `failed_count` by `metric_date`),
  `mcp_calls.by_tool` (sum of `call_count` for `tools/call` by
  `subject_name`), `mcp_calls.by_method` (sum of `call_count` by
  `method_name`), and `mcp_calls.rate_limited` (sum of
  `rate_limited_count`). Each is exposed on `:operations` only.
  `api_authorize` uses `RecordingStudioMcp::Api::Access.can_view?`
  (AdminRoot Accessible `:view`, the same check as the MCP admin section).
- Runtime dependency `recording_studio_metrics` `~> 0.2` (GitHub tag `v0.2.0`).

### Upgrade notes
- Bump to `0.12.0`. No migration. Usage logging is unchanged.
- Add `recording_studio_metrics` at tag `v0.2.0`.
- Keep `recording_studio_api` at tag `v0.6.11` (`~> 0.6`, `>= 0.6.11`, `< 0.7`).
- This gem does not call `RecordingStudioMetrics::Api.register!`. The host
  registers Metrics endpoints once:

```ruby
RecordingStudioMetrics::Api.register!(api: :operations)
```

## [0.11.0] - 2026-10-09

Optional MCP Apps widgets when RecordingStudio MCP UI is loaded.

### Added
- Endpoint tools include MCP Apps `_meta.ui.resourceUri` when `RecordingStudioApi.ui_for` names a widget that `RecordingStudio::MCP_UI.find` resolves. The URI is `ui://…?v=<digest>` of the packaged widget HTML, memoized per process per widget id so hosts that cache `ui://` by URI pick up HTML changes.
- `resources/list` and `resources/read` serve those same versioned `ui://` documents from `RecordingStudio::MCP_UI.package(...).to_mcp_resource`. `resources/read` accepts the versioned URI and the bare one. A grant sees a widget only when `actions_for_ui` finds an action on that grant's named API.
- Tree tools do not get UI meta. `tools/list` skips attach when the tool has no API endpoint name.

### Notes
- MCP UI is optional. This gem does not depend on it. Without that constant, tools and resources stay as they were.
- Widget buttons call the real API tool name. MCP does not dispatch aliases.
- Provider-agnostic MCP Apps metadata only. Clients that cannot load `ui://` still get the structured tool result.
- Requires `recording_studio_api` `>= 0.6.11` (`v0.6.11`). MCP UI is optional: pin `cursor/mcp-ui-engine-6ec3` (PR #1) when you want widgets.

### Upgrade notes
- Bump to `0.11.0`. Pin API `v0.6.11` (`~> 0.6`, `>= 0.6.11`).
- MCP UI is optional. Do not add it unless the host wants widgets.
- Register `ui:` on the API operation and the matching widget in MCP UI. No other wiring.

## [0.10.0] - 2026-10-08

### Added
- Tree tool `delete` when a type on the OauthClient's named API enables `destroy`. It is marked destructive. Types without destroy keep the previous tool list.
- Gem-registered `RecordingStudioApi.resource_handler` dispatch for `list`, `show`, `create`, `update`, `delete`, and `capability_action`. When a handler is registered, MCP skips scoped `load_recording` / authorize and calls the handler the same way Recording Studio API 0.6.9 does (`recording` and `parent_recording` nil, `id` set, handler owns lookup). Non-2xx handler statuses become MCP tool errors.

### Changed
- Require `recording_studio_api ~> 0.6` and `>= 0.6.9` (git tag `v0.6.9`).
- `type` enums stay the named API's `register_recordable_type_api` registry so operations MCP can list Support types that public MCP does not.

### Notes
- Types without a resource handler still use scoped lookup. A record outside the grant still 404s.

### Upgrade notes
- Bump to `0.10.0`. Pin API `v0.6.9`.
- Hosts that register Support (or other) resource handlers get those types on the named API's MCP. Ops clients bound under AdminRoot can list/show/create/update/delete/move Support content that lives under a Workspace.
- Clients see `delete` only when at least one advertised type enables destroy.

## [0.9.1] - 2026-10-07

### Added
- MCP admin (`:mcp`) lists ops MCP connection paths: `/recording_studio_mcp/apis/operations` and `/.well-known/oauth-protected-resource/recording_studio_mcp/apis/operations`, plus a hint to register ChatGPT and Grok Bot in Registered apps with `api_key: "operations"`. No OauthClient seeding. Public MCP and Workspace are unchanged.

### Upgrade notes
- Bump to `0.9.1`. Allow `section :mcp` on the admin root if you want the ops connection copy on AdminRoot.

## [0.9.0] - 2026-10-07

Staff/ops MCP clients authorize on the operations named API. Public MCP authorize is unchanged.

### Added
- Named-API MCP resource identities at `{mcp_mount_path}/apis/{api_key}` (for example `/recording_studio_mcp/apis/operations`). RFC 9728 metadata and `WWW-Authenticate` point `authorization_servers` at `/recording_studio_oauth/apis/{api_key}`.
- `RecordingStudioMcp.draw_named_api_well_known` for origin well-known on those paths. Draw it before Oauth `draw_origin_well_known`.
- Dummy names an `operations` API, registers `ops_ping` there, and covers ops MCP authorize with an operations OauthClient.

### Notes
- `api_key: "operations"` is the named API label, not a secret.
- Dummy and the development Gemfile pin `recording_studio_oauth` to git tag `v0.6.2` (ops clients + AdminRoot Connect).
- Oauth named-API registries still list only the API identifier, not MCP. Ops authorize/token should omit `resource` until Oauth registers `{mcp_mount}/apis/{api_key}`. Public MCP `resource` stays registered.

### Upgrade notes
- Bump to `0.9.0`.
- Pin Oauth `v0.6.2`.
- Call `RecordingStudioMcp.draw_named_api_well_known(self)` in host routes before Oauth origin well-known.
- Hosts that want ops MCP: define `config.api :operations`, register an operations OauthClient, Connect at `/recording_studio_oauth/apis/operations/oauth/authorize`, and point the MCP client at `/recording_studio_mcp/apis/operations`.

## [0.8.0] - 2026-10-06

### Added
- ChatGPT MCP Events webhook delivery on the existing authenticated MCP endpoint. `server/discover` advertises `"events": {}` when `config.events_enabled` is true (default false).
- `events/list`, `events/subscribe`, and `events/unsubscribe`. The first event is `recording.updated`, filtered by `recording_id`, driven by the same host `register_event` catalog as `notifications/resources/updated`. Hosts may add `event.webhook_event` schemas for more events.
- Signed Standard Webhooks deliveries (`webhook-id`, `webhook-timestamp`, `webhook-signature`, `X-MCP-Subscription-Id`), callback challenge verification, HTTPS-only public callbacks, and an outbound host allowlist hook.
- `recording_studio_mcp_event_subscriptions` (secret encrypted with Active Record encryption). Dummy enables events, saves a page to fire `recording.updated`, and has a local signed receiver at `/mcp_event_receiver`.

### Notes
- SSE progress, `resources/subscribe`, and `notifications/resources/updated` are unchanged. Polling, streaming delivery, and `gap` / `terminated` notifications are not implemented.

### Upgrade notes
- Bump to `0.8.0`.
- Run `bin/rails generate recording_studio_mcp:migrations` and `bin/rails db:migrate`.
- Set `config.events_enabled = true` to advertise events and accept subscriptions. Optional: `event_subscription_ttl`, `event_subscriptions_per_principal`, `event_callback_host_allowed`.

## [0.7.2] - 2026-10-06

### Changed
- Pin `recording_studio_oauth` to git tag `v0.6.0` (`~> 0.6`).
- Pin `recording_studio_api` to git tag `v0.6.1` (`~> 0.6.1`).
- Remove the temporary `RecordingStudio::Access.roles` shim. API 0.6.1 ranks grants through `AccessRoles` (Accessible 0.11).

### Notes
- Dummy turns on Oauth self-registered apps (`config.allow_self_registered_apps = true`) so MCP Inspector can RFC 7591 register after RFC 8414 discovery. Hosts stay off until they set the same flag and run Oauth migrations.

### Upgrade notes
- Bump to `0.7.2`. Pin Oauth `v0.6.0` and API `v0.6.1`.
- Run `bin/rails generate recording_studio_oauth:migrations` and `bin/rails db:migrate`.
- To let MCP Inspector self-register, set `config.allow_self_registered_apps = true` in the Oauth initializer. Keep `draw_origin_well_known`.

## [0.7.1] - 2026-10-05

### Fixed
- `server/discover` now returns the MCP `2026-07-28` DiscoverResult: `resultType`, `supportedVersions` (the four versions this endpoint speaks), the same `capabilities` as initialize, grant-aware `instructions`, `ttlMs` / `cacheScope`, and `serverInfo` under result `_meta["io.modelcontextprotocol/serverInfo"]`. ChatGPT (`openai-mcp`) was stopping after discover because the old body had only `protocolVersions` and top-level `serverInfo`, so it never called `tools/list`.
- Modern `tools/list` is a cacheable complete result. Modern `ping` and `tools/call` include `resultType` (CallToolResult is not cacheable). `tools/call` without a name is `-32602`.
- `MCP-Protocol-Version` that disagrees with `params._meta["io.modelcontextprotocol/protocolVersion"]` is JSON-RPC `-32020` with HTTP 400. A missing header still falls back to that `_meta` version, then to `2025-03-26`.

### Notes
- `supportedVersions` lists every version this server speaks, including legacy initialize revisions. Discover itself is always the `2026-07-28` result shape.
- Oauth pin is unchanged.

### Upgrade notes
- Bump to `0.7.1`. No host config change. Clients that call `server/discover` then `tools/list` (ChatGPT) now see tools.

## [0.7.0] - 2026-10-05

### Added
- Protocol revisions `2025-03-26`, `2025-06-18`, `2025-11-25` (legacy initialize + `resources/subscribe` + GET SSE), and `2026-07-28` (modern `subscriptions/listen`). Each request uses the negotiated version.
- `RecordingStudioMcp.register_event` names events that may notify. A block can set `on`, `types`, and `if`. `register_event("recording updated")` with no block keeps the built-in after-save trigger for every recordable type. Custom names fire only through `RecordingStudioMcp.notify`. `notify` with an unregistered name raises `ArgumentError`. `resources.subscribe` is advertised only when at least one event is registered.
- Recordings the AccessGrant can reach are MCP resources at stable `recording://{id}` URIs. `resources/list`, `resources/read`, `resources/templates/list`, and subscribe share those access checks. The wire update is URI only.
- A save never writes the SSE stream. After commit, MCP enqueues onto each subscribed connection. The stream writer drains the queue. A full queue or a write timeout drops that subscriber and leaves the saver alone.
- On Postgres, delivery fans out with `LISTEN`/`NOTIFY` (event name + recording id). Each process re-checks AccessGrant and its local subscribers. Other databases stay in-process.
- Legacy clients subscribe with `resources/subscribe` / `resources/unsubscribe` and receive `notifications/resources/updated` on the GET SSE listening stream (`Mcp-Session-Id` in memory, dropped on disconnect).
- `2026-07-28` clients use `subscriptions/listen` with `resourceSubscriptions`. The listen POST reuses the Streamable HTTP SSE writer. The first event is `notifications/subscriptions/acknowledged`; later updates carry `io.modelcontextprotocol/subscriptionId`. When the server ends the stream, it writes the listen completion result before close.
- `server/discover` lists the versions this endpoint speaks.
- Dummy registers `recording updated` and `page commented`. `/pages` lists pages the signed-in person can see, each with an inline save form. Home still has Edit recording.

### Notes
- Event registration lives in this gem, next to `register_skill`. It is not an API `register_endpoint`. The API gem has no notification registry.
- `tools.listChanged` stays `false`. No persistent subscriptions. No OAuth dynamic client registration.
- `2026-07-28` `resources/read` not found is `-32602`. `2025-xx` keeps `-32002`. Legacy subscribe for an unknown or inaccessible URI is `-32002`. Cacheable result fields (`resultType`, `ttlMs`, `cacheScope`) appear only on `2026-07-28` sessions.

### Upgrade notes
- Bump to `0.7.0`. Optional: `RecordingStudioMcp.register_event("recording updated")` when clients should watch items. The no-block form is the same as today's built-in trigger.
- Hosts that need a custom event: `register_event("comment added")` then `RecordingStudioMcp.notify("comment added", recording:)`.
- Clients that want live updates must subscribe after initialize. On `2025-03-26` / `2025-06-18` / `2025-11-25`, open GET with `Accept: text/event-stream` and send `Mcp-Session-Id`. On `2026-07-28`, POST `subscriptions/listen` instead of GET.
- Any `record!` / `revise` / `log_event!` on a subscribed recording counts as updated when a registered event uses `on :recording_updated`, including content, attachments stored as events, and status.
- Postgres hosts: run more than one Puma worker. Updates fan out through `LISTEN`/`NOTIFY`. Other databases notify only subscribers in the same process.

## [0.6.0] - 2026-10-05

### Added
- Streamable HTTP progress for `tools/call` when `params._meta.progressToken` is a string or integer and `Accept` includes `text/event-stream`. Other methods stay single JSON.
- Per-request MCP context with `progress` / `disconnected?`, a thread-safe SSE writer, and one usage log per POST (duration until completion or disconnect).
- Dummy-only `demo_progress` registered endpoint that emits delayed progress then a final result.

### Changed
- Pin `recording_studio_api` to `~> 0.6` (git tag `v0.6.0`).
- Pin `recording_studio_oauth` to git tag `v0.5.6`.
- Dummy and development also pin Accessible `v0.11.1`, Admin `v2.0.4`, Attachable `v0.7.1`, Site settings `v0.1.3`, Root Switchable `v0.5.3`, and Recording Studio `v4.2.2`.
- Dummy Accessible schema includes access invitations and stores access roles as strings (`view`, `edit`, `admin`).
- Streamed `tools/call` passes the per-request context as API `progress_reporter`. JSON-only calls leave it `nil`.
- Removed `RecordingStudioMcp.register_host_tool`. Dummy `demo_progress` registers through `RecordingStudioApi.register_endpoint` and calls `context.progress` / `context.cancelled?`.

### Notes
- Protocol versions remain `2025-03-26` and `2025-06-18`. `tools.listChanged` stays `false`.
- When Accessible 0.11 is loaded, MCP exposes `RecordingStudio::Access.roles` as `AccessRoles::ORDER` so API 0.6 can rank grants.

### Upgrade notes
- Depend on `recording_studio_api ~> 0.6`. Streamed `tools/call` needs API 0.6 `progress_reporter` on endpoint and capability contexts.
- Pin Oauth `v0.5.6` (API `>= 0.5.2, < 0.7`).
- Stop calling `RecordingStudioMcp.register_host_tool`. Register extra tools with `RecordingStudioApi.register_endpoint`.
- Hosts on Accessible 0.11: run Accessible migrations. MCP defines `RecordingStudio::Access.roles` from `AccessRoles::ORDER` when that map is missing.

## [0.5.0] - 2026-09-30

### Added
- The gem registers a Recording Studio Admin section titled MCP admin. Its Registered apps link opens Oauth's admin section.
- MCP usage is logged per call and rolled up by day. The MCP admin section charts the last 4 weeks and links to a Usage screen.

### Upgrade notes
- Depend on `recording_studio_admin ~> 2.0` (Oauth 0.2 already pulls it in).
- On the admin root, allow `section :mcp`.
- On the admin home section, link MCP to `admin_section_path("mcp")`.
- Run `bin/rails generate recording_studio_mcp:migrations` and `bin/rails db:migrate`.
- Schedule `rake recording_studio_mcp:maintain_usage` so raw logs older than 30 days are deleted after the daily totals are rebuilt.
- Hosts that do not mount admin still record usage. They do not see the widget.

## [0.4.0] - 2026-09-30

### Added
- `RecordingStudioMcp.register_skill` registers candidate skills. Clients discover and read the exposed set with `skills/list`, `skills/get`, and `resources/read`.

### Upgrade notes
- Optional. Existing `initialize`, `ping`, `tools/list`, and `tools/call` clients keep working. A host that wants a narrower skill set sets `config.skill_policy`.

## [0.3.2] - 2026-09-14

### Added
- MCP-owned RFC 9728 protected-resource metadata at `/.well-known/oauth-protected-resource/recording_studio_mcp` (host alias). `resource` is the MCP URL. `authorization_servers` still points at Oauth.
- `config.mcp_mount_path` (default `/recording_studio_mcp`).
- After boot, syncs `RecordingStudioOauth.configuration.mcp_mount_path` so Oauth 0.2+ authorize accepts the MCP resource identity.

### Changed
- Unauthenticated MCP calls return `WWW-Authenticate` `resource_metadata` for the MCP path, not the unsuffixed origin well-known URL.
- Default `oauth_protected_resource_path` is now `/.well-known/oauth-protected-resource/recording_studio_mcp`.

### Upgrade notes
- Pin Oauth to `>= 0.2.0` (branch `cursor/mcp-protected-resource-identity-607a` until tagged).
- Draw Oauth origin well-known in the host: `RecordingStudioOauth::ProtectedResourceRegistry.draw_origin_well_known(self)`. That serves MCP and API path-inserted metadata. Origin unsuffixed `/.well-known/oauth-protected-resource` is 404 by default; ChatGPT and API clients keep using `/recording_studio_oauth/.well-known/oauth-protected-resource`.
- You may still alias the MCP well-known path to `recording_studio_mcp/oauth_discoveries#protected_resource` if you prefer MCP-owned discovery over Oauth's draw helper.
- Set `config.mcp_mount_path` if the engine is not mounted at `/recording_studio_mcp`, and keep `oauth_protected_resource_path` aligned with RFC 9728 (`/.well-known/oauth-protected-resource` + mount path).

## [0.3.1] - 2026-09-10

### Added
- Optional `config.instructions_suffix`. A String or `->(access_grant:) { ... }` is appended after the built-in initialize instructions.

### Changed
- Endpoint initialize text now teaches `tools/list`, names the endpoint-only grant, and tells clients to fetch item detail before generating UI.

### Upgrade notes
- Optional `config.instructions_suffix` (String or `->(access_grant:) { ... }`). Richer default endpoint initialize blurb. No OAuth, tool, or connect changes. Hosts that want product-specific MCP guidance set the suffix.

## [0.3.0] - 2026-09-09

### Added
- One MCP tool per `RecordingStudioApi.register_endpoint` entry. Tool name matches the endpoint name. Path tokens and `input_contract` fields become the tool `inputSchema`.
- Dynamic initialize instructions from the grant's tool surface.

### Changed
- Tree tools (`list`, `show`, `create`, `update`, `capability_action`, `describe`) appear only when the named API has recordable types.
- Catalog-only hosts no longer advertise empty tree tools.
- Mixed hosts list tree tools first, then endpoint tools sorted by name.
- `tools/call` for a GET registered endpoint counts as a read for API rate limiting.

### Upgrade notes
- Pin `recording_studio_api` to `~> 0.5.4`.
- Catalog-only hosts now see endpoint tools on `tools/list`. Clients that assumed the six tree names always exist need to read the advertised list.
- Tree tools are omitted when the named API has no recordable types. Do not tell those clients to call `describe` before create.
- Do not `register_endpoint` with a tree tool name. MCP raises a configuration error if an endpoint is named `list`, `show`, `create`, `update`, `capability_action`, or `describe`.

## [0.2.1] - 2026-09-07

### Added
- Dummy-only “Try MCP” and “Sample POST” on `/docs/mcp`: mint a Seed MCP App token, probe MCP, then prove the Bearer grant resolves through the same post-auth MCP path (without nesting a full inner HTTP request that resets Current).

### Upgrade notes
- Dummy-only helper. No host upgrade required.

## [0.2.0] - 2026-09-07

### Added
- Initialize instructions that teach clients to describe types before writes, use top-level fields, and follow pagination tokens.
- Typed writable-field details and capability action input contracts in `describe`.
- Explicit tool titles plus read-only, destructive, idempotent, and closed-world (`openWorldHint: false`) annotations.
- Origin allowlisting and `MCP-Protocol-Version` validation for Streamable HTTP requests.

### Changed
- Report `tools.listChanged: false` because this endpoint does not send live tool-list updates.
- Clarify that the Oauth Bearer intentionally works with both MCP and its named API through the same AccessGrant.

### Upgrade notes
- `describe.writable_fields` now contains field objects instead of field-name strings. Read each object's `name`, `required`, `type`, optional `allowed_values`, and optional `immutable_on_update`.
- Browser clients with a cross-origin MCP connection must add their exact origin to `allowed_origins`. Native clients without an `Origin` header continue to work.
- Send the negotiated `MCP-Protocol-Version` after initialize. Missing headers use the MCP `2025-03-26` backwards-compatible default; unsupported versions return `400`.

## [0.1.0] - 2026-09-03

### Added
- Mountable engine with a remote Streamable HTTP MCP endpoint.
- Unauthenticated calls return `401` with `WWW-Authenticate` pointing at Oauth RFC 9728 protected-resource metadata.
- Bearer authentication through `RecordingStudioApi.access_grant_from_authorization_header`.
- Authorization through the same Accessible AccessGrant as API.
- Parameterized tools `list`, `show`, `create`, `update`, `capability_action`, and `describe` over the named API the OauthClient is bound to.
- Grant-aware `tools/list` with a `type` enum, `listChanged: true`, and `structuredContent` on tool results.
- Create and update take writable fields at the request root. `list` accepts `pagination_token`.
- Dummy host that stacks Oauth + API + MCP, seeds a public PKCE client, and proves Connect then a tool call.

### Upgrade notes
- First release. Mount after API and Oauth. Register the MCP app as an OauthClient. Do not add a second authorization server.

[Unreleased]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.58.0...HEAD
[0.58.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.57.3...v0.58.0
[0.57.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.57.2...v0.57.3
[0.57.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.57.1...v0.57.2
[0.57.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.57.0...v0.57.1
[0.57.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.56.3...v0.57.0
[0.56.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.56.2...v0.56.3
[0.56.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.56.1...v0.56.2
[0.56.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.56.0...v0.56.1
[0.56.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.55.0...v0.56.0
[0.55.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.13...v0.55.0
[0.54.13]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.12...v0.54.13
[0.54.12]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.11...v0.54.12
[0.54.11]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.10...v0.54.11
[0.54.10]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.9...v0.54.10
[0.54.9]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.8...v0.54.9
[0.54.8]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.7...v0.54.8
[0.54.7]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.6...v0.54.7
[0.54.6]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.5...v0.54.6
[0.54.5]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.4...v0.54.5
[0.54.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.3...v0.54.4
[0.54.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.2...v0.54.3
[0.54.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.1...v0.54.2
[0.54.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.54.0...v0.54.1
[0.54.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.53.1...v0.54.0
[0.53.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.53.0...v0.53.1
[0.53.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.52.4...v0.53.0
[0.52.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.52.3...v0.52.4
[0.52.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.52.2...v0.52.3
[0.52.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.52.1...v0.52.2
[0.52.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.52.0...v0.52.1
[0.52.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.51.0...v0.52.0
[0.51.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.50.1...v0.51.0
[0.50.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.50.0...v0.50.1
[0.50.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.49.0...v0.50.0
[0.49.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.48.1...v0.49.0
[0.48.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.48.0...v0.48.1
[0.48.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.47.1...v0.48.0
[0.47.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.47.0...v0.47.1
[0.47.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.46.0...v0.47.0
[0.46.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.45.2...v0.46.0
[0.45.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.45.1...v0.45.2
[0.45.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.45.0...v0.45.1
[0.45.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.44.0...v0.45.0
[0.44.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.5...v0.44.0
[0.43.5]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.4...v0.43.5
[0.43.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.3...v0.43.4
[0.43.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.2...v0.43.3
[0.43.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.1...v0.43.2
[0.43.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.43.0...v0.43.1
[0.43.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.42.1...v0.43.0
[0.42.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.42.0...v0.42.1
[0.42.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.41.1...v0.42.0
[0.41.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.41.0...v0.41.1
[0.41.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.40.2...v0.41.0
[0.40.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.40.1...v0.40.2
[0.40.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.40.0...v0.40.1
[0.40.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.39.2...v0.40.0
[0.39.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.39.1...v0.39.2
[0.39.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.39.0...v0.39.1
[0.39.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.38.0...v0.39.0
[0.38.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.37.4...v0.38.0
[0.37.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.37.3...v0.37.4
[0.37.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.37.2...v0.37.3
[0.37.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.37.1...v0.37.2
[0.37.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.37.0...v0.37.1
[0.37.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.5...v0.37.0
[0.36.5]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.4...v0.36.5
[0.36.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.3...v0.36.4
[0.36.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.2...v0.36.3
[0.36.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.1...v0.36.2
[0.36.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.36.0...v0.36.1
[0.36.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.35.0...v0.36.0
[0.35.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.34.1...v0.35.0
[0.34.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.34.0...v0.34.1
[0.34.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.33.3...v0.34.0
[0.33.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.33.2...v0.33.3
[0.33.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.33.1...v0.33.2
[0.33.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.33.0...v0.33.1
[0.33.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.32.0...v0.33.0
[0.32.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.31.2...v0.32.0
[0.31.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.31.1...v0.31.2
[0.31.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.31.0...v0.31.1
[0.31.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.30.3...v0.31.0
[0.30.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.30.2...v0.30.3
[0.30.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.30.1...v0.30.2
[0.30.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.30.0...v0.30.1
[0.30.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.29.0...v0.30.0
[0.29.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.28.0...v0.29.0
[0.28.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.27.0...v0.28.0
[0.27.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.26.1...v0.27.0
[0.26.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.26.0...v0.26.1

[0.26.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.25.0...v0.26.0
[0.25.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.24.2...v0.25.0
[0.24.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.24.1...v0.24.2
[0.24.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.24.0...v0.24.1
[0.24.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.23.2...v0.24.0
[0.23.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.23.1...v0.23.2
[0.23.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.23.0...v0.23.1
[0.23.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.22.0...v0.23.0
[0.22.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.21.1...v0.22.0
[0.21.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.21.0...v0.21.1
[0.21.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.20.2...v0.21.0
[0.20.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.20.1...v0.20.2
[0.20.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.20.0...v0.20.1
[0.20.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.19.0...v0.20.0
[0.19.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.18.0...v0.19.0
[0.18.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.17.0...v0.18.0
[0.17.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.16.0...v0.17.0
[0.16.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.15.0...v0.16.0
[0.15.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.14.4...v0.15.0
[0.14.4]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.14.3...v0.14.4
[0.14.3]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.14.2...v0.14.3
[0.14.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.14.0...v0.14.2
[0.14.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.13.1...v0.14.0
[0.13.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.13.0...v0.13.1
[0.13.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.12.1...v0.13.0
[0.12.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.12.0...v0.12.1
[0.12.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.9.1...v0.10.0
[0.9.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.7.2...v0.8.0
[0.7.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.7.1...v0.7.2
[0.7.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.3.2...v0.4.0
[0.3.2]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/releases/tag/v0.3.0
[0.2.1]: https://github.com/bowerbird-app/RecordingStudio_MCP/releases/tag/v0.2.1
[0.2.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/releases/tag/v0.2.0
[0.1.0]: https://github.com/bowerbird-app/RecordingStudio_MCP/releases/tag/v0.1.0
