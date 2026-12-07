# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"
require "base64"
require "net/http"

class McpInboxWatchTest < ActionDispatch::IntegrationTest
  self.use_transactional_tests = false

  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper

  setup do
    Dummy::McpEventInbox.clear!
    RecordingStudioMcp::CallbackVerifier.reset_cache!
    ActiveJob::Base.queue_adapter = :test
    @user = create_user
    @other = create_user(email: "other-#{SecureRandom.hex(4)}@example.com")
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    _other_root, @other_access = create_access_recording_for(user: @other)
    @pkce = pkce_pair
    @oauth_client, = create_oauth_client(name: "MCP Inbox App")
    @other_client, = create_oauth_client(name: "Other Inbox App")
    Current.actor = @user
    @page_recording = @root_recording.record(Page, actor: @user) { |page| page.title = "Inbox watch page" }
    @secret = "whsec_#{Base64.strict_encode64('e' * 32)}"
    @url = "https://receiver.example.test/mcp_event_receiver"
  end

  teardown do
    ActiveSupport::CurrentAttributes.clear_all if defined?(ActiveSupport::CurrentAttributes)
    Dummy::McpEventInbox.clear!
    RecordingStudioMcp::CallbackVerifier.reset_cache!
  end

  test "engine does not subscribe after_service when Notifications is absent" do
    refute defined?(RecordingStudioNotifications)
    RecordingStudioMcp::InboxObserver.instance_variable_set(:@installed, nil)
    RecordingStudioMcp::InboxObserver.install!

    handlers = RecordingStudio.configuration.hooks.instance_variable_get(:@registry)[:after_service] || []
    refute handlers.any? { |hook| hook[:handler] == RecordingStudioMcp::InboxObserver }
  end

  test "chatgpt can subscribe to inbox.changed with no recording id" do
    token = issue_delegated_token
    headers = json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )

    post "/recording_studio_mcp",
         params: rpc("events/list").to_json,
         headers: headers
    assert_response :success
    names = JSON.parse(response.body).dig("result", "events").map { |event| event["name"] }
    assert_includes names, "inbox.changed"
    assert_includes names, "recording.updated"

    created = subscribe_inbox(headers)
    sub = RecordingStudioMcp::EventSubscription.find(created["id"])
    args = sub.arguments.stringify_keys
    assert_equal "inbox.changed", sub.event_name
    refute args.key?("recording_id")
    assert_equal "User", args["actor_type"]
    assert_equal @user.id.to_s, args["actor_id"]

    stub_local_callback do
      assert_performed_jobs 1, only: RecordingStudioMcp::DeliverEventWebhookJob do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    end

    delivery = Dummy::McpEventInbox.deliveries.last
    assert delivery.verified
    assert_equal "inbox.changed", delivery.body["name"]
    assert_equal true, delivery.body.dig("data", "changed")
    refute delivery.body["data"].key?("title")
    refute delivery.body["data"].key?("body")
    refute delivery.body["data"].key?("recording_id")
  end

  test "inbox.changed still posts when the rebuilt grant owner check refuses" do
    token = issue_delegated_token(role: "edit")
    headers = json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )
    created = subscribe_inbox(headers)
    subscription = RecordingStudioMcp::EventSubscription.find(created["id"])
    accessible_calls = []
    grant_authorized_calls = []

    # The rebuilt job grant has no OAuth credential. Make its actor the inbox
    # person so an old same_actor? short-circuit would take AccessGrant#authorized?
    # (stubbed false) and skip Accessible — this test would then fail to deliver.
    stub_access_grant_actor(@user) do
      stub_access_grant_authorized(lambda { |recording:, role:, include_trashed: false|
        grant_authorized_calls << { recording: recording, role: role, include_trashed: include_trashed }
        false
      }) do
        stub_accessible_authorized(lambda { |actor:, recording:, role:|
          accessible_calls << { actor: actor, recording: recording, role: role }
          true
        }) do
          stub_local_callback do
            assert_performed_jobs 1, only: RecordingStudioMcp::DeliverEventWebhookJob do
              RecordingStudioMcp.notify_inbox_changed(actor: @user)
            end
          end
        end
      end
    end

    delivery = Dummy::McpEventInbox.deliveries.last
    assert delivery, "expected a signed inbox.changed POST"
    assert delivery.verified
    assert_equal "inbox.changed", delivery.body["name"]
    assert(accessible_calls.any? { |call| call[:actor] == @user && call[:role] == :view })
    assert_empty grant_authorized_calls
    assert RecordingStudioMcp::WebhookDispatch.delivery_allowed?(
      subscription: subscription.reload, actor: @user
    )
  end

  test "expire_past_ttl! expires a lapsed row without counting it toward the cap" do
    original_cap = RecordingStudioMcp.configuration.event_subscriptions_per_principal
    RecordingStudioMcp.configuration.event_subscriptions_per_principal = 1
    lapsed = RecordingStudioMcp::EventSubscription.create!(
      id: "sub_#{SecureRandom.hex(12)}",
      owner_principal_id: @oauth_client.id.to_s,
      access_recording_id: @access_recording.id,
      event_name: "inbox.changed",
      arguments: { "actor_type" => "User", "actor_id" => @user.id.to_s },
      callback_url: @url,
      callback_secret: @secret,
      status: "active",
      failure_count: 2,
      expires_at: 1.hour.ago
    )

    changed = RecordingStudioMcp::EventSubscription.expire_past_ttl!
    assert_operator changed, :>=, 1
    lapsed.reload
    assert_equal RecordingStudioMcp::EventSubscription::EXPIRED, lapsed.status
    assert_equal "expired", lapsed.last_error
    assert_equal 2, lapsed.failure_count

    token = issue_delegated_token
    headers = json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )
    created = subscribe_inbox(headers)
    assert created["id"].present?
    assert_equal 1, RecordingStudioMcp::EventSubscription.where(
      owner_principal_id: @oauth_client.id.to_s, status: "active"
    ).count
  ensure
    RecordingStudioMcp.configuration.event_subscriptions_per_principal = original_cap
  end

  test "a subscription past its ttl is marked expired instead of left active" do
    subscription = RecordingStudioMcp::EventSubscription.create!(
      id: "sub_#{SecureRandom.hex(12)}",
      owner_principal_id: @oauth_client.id.to_s,
      access_recording_id: @access_recording.id,
      event_name: "inbox.changed",
      arguments: { "actor_type" => "User", "actor_id" => @user.id.to_s },
      callback_url: @url,
      callback_secret: @secret,
      status: "active",
      expires_at: 1.hour.ago
    )

    RecordingStudioMcp::DeliverEventWebhookJob.perform_now(
      subscription_id: subscription.id,
      event_id: "evt_expired"
    )

    subscription.reload
    assert_equal RecordingStudioMcp::EventSubscription::EXPIRED, subscription.status
    assert_equal "expired", subscription.last_error
    assert_equal 0, subscription.failure_count
  end

  test "another person's inbox signal does not deliver" do
    token = issue_delegated_token
    headers = json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )
    subscribe_inbox(headers)

    stub_local_callback do
      assert_no_performed_jobs only: RecordingStudioMcp::DeliverEventWebhookJob do
        RecordingStudioMcp.notify_inbox_changed(actor: @other)
      end
    end
  end

  test "modern listen on inbox:// receives inbox changed for the same person" do
    token = issue_delegated_token

    finisher = Thread.new do
      sleep 0.2
      RecordingStudioMcp.notify_inbox_changed(actor: @user)
      sleep 0.2
      RecordingStudioMcp.notify_inbox_changed(actor: @other)
      sleep 0.2
      RecordingStudioMcp::Connections.each(&:finish!)
    end

    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 8,
           method: "subscriptions/listen",
           params: {
             notifications: { resourceSubscriptions: ["inbox://"] },
             _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28" }
           }
         }.to_json,
         headers: {
           "Content-Type" => "application/json",
           "Accept" => "application/json, text/event-stream",
           "Authorization" => "Bearer #{token}",
           "MCP-Protocol-Version" => "2026-07-28",
           "Mcp-Method" => "subscriptions/listen"
         }

    finisher.join
    assert_response :success
    events = sse_events(response.body)
    updated = events.select { |event| event["method"] == "notifications/resources/updated" }

    assert_equal 1, updated.size
    assert_equal "inbox://", updated.first.dig("params", "uri")
  end

  test "recording.updated still fires after an inbox watch is installed" do
    token = issue_delegated_token
    uri = "recording://#{@page_recording.id}"

    finisher = Thread.new do
      sleep 0.2
      Current.actor = @user
      @root_recording.revise(@page_recording, actor: @user) { |page| page.title = "Still watching recordings" }
      sleep 0.4
      RecordingStudioMcp::Connections.each(&:finish!)
    end

    post "/recording_studio_mcp",
         params: {
           jsonrpc: "2.0",
           id: 9,
           method: "subscriptions/listen",
           params: {
             notifications: { resourceSubscriptions: [uri] },
             _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28" }
           }
         }.to_json,
         headers: {
           "Content-Type" => "application/json",
           "Accept" => "application/json, text/event-stream",
           "Authorization" => "Bearer #{token}",
           "MCP-Protocol-Version" => "2026-07-28",
           "Mcp-Method" => "subscriptions/listen"
         }

    finisher.join
    assert_response :success
    updated = sse_events(response.body).find { |event| event["method"] == "notifications/resources/updated" }
    assert_equal uri, updated.dig("params", "uri")
  end

  private

  def subscribe_inbox(headers)
    warm_callback_cache
    post "/recording_studio_mcp",
         params: rpc(
           "events/subscribe",
           name: "inbox.changed",
           arguments: {},
           delivery: { mode: "webhook", url: @url, secret: @secret },
           cursor: nil
         ).to_json,
         headers: headers
    assert_response :success, response.body
    JSON.parse(response.body).fetch("result")
  end

  def warm_callback_cache
    stub_local_callback do
      RecordingStudioMcp::CallbackVerifier.verify!(
        principal_id: @oauth_client.id.to_s,
        url: @url,
        secret: @secret,
        subscription_id: "sub_preverify"
      )
    end
    Current.actor = @user
  end

  def stub_local_callback
    receiver = open_session
    original = RecordingStudioMcp::CallbackHttp.method(:post)
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post) do |_url, body:, headers:|
      receiver.post "/mcp_event_receiver",
                    params: body,
                    headers: {
                      "CONTENT_TYPE" => "application/json",
                      "webhook-id" => headers["webhook-id"],
                      "webhook-timestamp" => headers["webhook-timestamp"],
                      "webhook-signature" => headers["webhook-signature"],
                      "X-MCP-Subscription-Id" => headers["X-MCP-Subscription-Id"]
                    }
      status = receiver.response.status
      klass = status.between?(200, 299) ? Net::HTTPOK : Net::HTTPInternalServerError
      result = klass.new("1.1", status.to_s, "OK")
      result.instance_variable_set(:@read, true)
      result.define_singleton_method(:body) { receiver.response.body }
      result
    end
    yield
  ensure
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post, original)
  end

  def json_headers
    { "Content-Type" => "application/json", "Accept" => "application/json" }
  end

  def rpc(method, **params)
    { jsonrpc: "2.0", id: SecureRandom.random_number(1_000), method: method, params: params }
  end

  def sse_events(body)
    body.to_s.split("\n\n").filter_map do |block|
      line = block.lines.map(&:rstrip).find { |entry| entry.start_with?("data: ") }
      next unless line

      JSON.parse(line.delete_prefix("data: "))
    end
  end

  def issue_delegated_token(role: "view")
    issue_token(user: @user, oauth_client: @oauth_client, access_recording: @access_recording, role: role)
  end

  # Dummy runs Minitest 6, which has no Object#stub. Restore the original
  # Accessible singleton method after the block.
  def stub_accessible_authorized(implementation)
    singleton = RecordingStudioAccessible.singleton_class
    original = singleton.instance_method(:authorized?)
    singleton.define_method(:authorized?, implementation)
    yield
  ensure
    singleton.define_method(:authorized?, original) if original
  end

  def stub_access_grant_authorized(implementation)
    klass = RecordingStudioApi::AccessGrant
    original = klass.instance_method(:authorized?)
    klass.define_method(:authorized?, implementation)
    yield
  ensure
    klass.define_method(:authorized?, original) if original
  end

  def stub_access_grant_actor(person)
    klass = RecordingStudioApi::AccessGrant
    original = klass.instance_method(:actor)
    klass.define_method(:actor) { person }
    yield
  ensure
    klass.define_method(:actor, original) if original
  end

  def issue_token(user:, oauth_client:, access_recording:, role: "view")
    pkce = pkce_pair
    approved = approve_delegated_oauth(
      oauth_client: oauth_client,
      user: user,
      access_recording: access_recording,
      role: role,
      pkce: pkce
    )
    post "/recording_studio_api/oauth/token", params: {
      grant_type: "authorization_code",
      client_id: oauth_client.client_id,
      code: approved.fetch(:code),
      redirect_uri: "http://127.0.0.1/callback",
      code_verifier: pkce.fetch(:verifier)
    }
    assert_response :success, response.body
    JSON.parse(response.body).fetch("access_token")
  end
end
