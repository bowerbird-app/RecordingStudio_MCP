# frozen_string_literal: true

require "test_helper"
require "devise/test/integration_helpers"
require "base64"
require "net/http"

class McpEventDeliveryLimitsTest < ActionDispatch::IntegrationTest
  include OauthDummyHelpers
  include Devise::Test::IntegrationHelpers
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  setup do
    Dummy::McpEventInbox.clear!
    RecordingStudioMcp::CallbackVerifier.reset_cache!
    ActiveJob::Base.queue_adapter = :test
    RecordingStudioMcp.configuration.events_enabled = true
    RecordingStudioMcp::EventDeliverySetting.reset_cache!
    RecordingStudioMcp::EventDeliveryWindow.delete_all if RecordingStudioMcp::EventDeliveryWindow.table_available?
    RecordingStudioMcp::EventDeliverySetting.delete_all if RecordingStudioMcp::EventDeliverySetting.table_available?
    @previous = capture_delivery_config
    @user = create_user
    @root_recording, @access_recording = create_access_recording_for(user: @user)
    @oauth_client, = create_oauth_client(name: "MCP Delivery Limits App")
    Current.actor = @user
    @secret = "whsec_#{Base64.strict_encode64('d' * 32)}"
    @url = "https://receiver.example.test/mcp_event_receiver"
  end

  teardown do
    restore_delivery_config(@previous)
    RecordingStudioMcp::EventDeliverySwitch.enable!
    ActiveSupport::CurrentAttributes.clear_all if defined?(ActiveSupport::CurrentAttributes)
    Dummy::McpEventInbox.clear!
    RecordingStudioMcp::CallbackVerifier.reset_cache!
  end

  test "many inbox.changed events in the burst window become one POST" do
    RecordingStudioMcp.configuration.event_coalesce_window = 2.seconds
    headers = subscribe_headers
    subscribe_inbox(headers)

    stub_local_callback do
      assert_enqueued_jobs 1, only: RecordingStudioMcp::DeliverEventWebhookJob do
        5.times { RecordingStudioMcp.notify_inbox_changed(actor: @user) }
      end
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: 1.minute.from_now)
    end

    assert_equal 1, Dummy::McpEventInbox.deliveries.size
    payload = Dummy::McpEventInbox.deliveries.last.body
    assert_equal "inbox.changed", payload["name"]
    assert_equal true, payload.dig("data", "changed")
    assert_equal 5, payload.dig("data", "count")
    assert_equal 5, payload.dig("data", "event_ids").size
    assert_equal payload["eventId"], payload.dig("data", "event_ids").last
  end

  test "the delivery cap defers a POST until the period resets" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 1
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute
    headers = subscribe_headers
    subscribe_inbox(headers)

    posts = stub_successful_posts do
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    end
    assert_equal 1, posts.size

    posts = stub_successful_posts do
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    end
    assert_equal 0, posts.size
    assert_enqueued_jobs 1, only: RecordingStudioMcp::DeliverEventWebhookJob

    posts = []
    travel 1.minute + 1.second do
      posts = stub_successful_posts do
        perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current)
      end
    end

    assert_equal 1, posts.size
  end

  test "events absorbed while a capped POST is in flight are delivered after the period" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 1
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute
    created = subscribe_inbox(subscribe_headers)
    subscription_id = created["id"]
    actor_id = @user.id.to_s
    posts = []
    absorbed = false
    original = RecordingStudioMcp::CallbackHttp.method(:post)
    http_ok = method(:ok_http_response)
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post) do |_url, body:, headers:|
      posts << JSON.parse(body)
      unless absorbed
        absorbed = true
        2.times do |index|
          RecordingStudioMcp::EventDeliveryWindow.absorb(
            subscription_id: subscription_id,
            event_id: "evt_capped_#{index}",
            actor_type: "User",
            actor_id: actor_id
          )
        end
      end
      http_ok.call
    end
    begin
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    ensure
      RecordingStudioMcp::CallbackHttp.define_singleton_method(:post, original)
    end

    assert_equal 1, posts.size
    window = RecordingStudioMcp::EventDeliveryWindow.find(subscription_id)
    assert_equal 2, window.event_count
    assert_includes window.event_ids, "evt_capped_0"
    assert_includes window.event_ids, "evt_capped_1"

    later = []
    travel 1.minute + 1.second do
      later = stub_successful_posts do
        perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current)
      end
    end

    assert_equal 1, later.size
    assert_equal 2, later.last.dig("data", "count")
    assert_includes later.last.dig("data", "event_ids"), "evt_capped_0"
    assert_includes later.last.dig("data", "event_ids"), "evt_capped_1"
    covered = posts.sum { |payload| payload.dig("data", "count").to_i } +
              later.sum { |payload| payload.dig("data", "count").to_i }
    assert_equal 3, covered
  end

  test "an event absorbed between claim and POST is delivered on a follow-up POST" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    created = subscribe_inbox(subscribe_headers)
    subscription_id = created["id"]
    actor_id = @user.id.to_s
    posts = []
    absorbed = false
    original = RecordingStudioMcp::CallbackHttp.method(:post)
    http_ok = method(:ok_http_response)
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post) do |_url, body:, headers:|
      posts << JSON.parse(body)
      unless absorbed
        absorbed = true
        RecordingStudioMcp::EventDeliveryWindow.absorb(
          subscription_id: subscription_id,
          event_id: "evt_during_dispatch",
          actor_type: "User",
          actor_id: actor_id
        )
      end
      http_ok.call
    end
    begin
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current)
    ensure
      RecordingStudioMcp::CallbackHttp.define_singleton_method(:post, original)
    end

    counts = posts.map { |payload| payload.dig("data", "count").to_i }
    ids = posts.flat_map { |payload| Array(payload.dig("data", "event_ids")) }
    assert_equal 2, counts.sum
    assert_includes ids, "evt_during_dispatch"
    assert_equal 2, posts.size
    window = RecordingStudioMcp::EventDeliveryWindow.find(subscription_id)
    assert_equal 0, window.event_count
  end

  test "the runtime switch stops enqueue and POST, then resumes" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    headers = subscribe_headers
    subscribe_inbox(headers)

    RecordingStudioMcp::EventDeliverySwitch.disable!
    refute RecordingStudioMcp::EventDeliverySwitch.enabled?

    assert_no_enqueued_jobs only: RecordingStudioMcp::DeliverEventWebhookJob do
      RecordingStudioMcp.notify_inbox_changed(actor: @user)
    end
    window = RecordingStudioMcp::EventDeliveryWindow.first
    assert window
    assert_operator window.event_count, :>=, 1

    posts = stub_successful_posts do
      RecordingStudioMcp::EventDeliverySwitch.enable!
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current)
    end
    assert_equal 1, posts.size

    RecordingStudioMcp::EventDeliverySwitch.enable!
    posts = stub_successful_posts do
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    end
    assert_equal 1, posts.size

    RecordingStudioMcp::EventDeliverySwitch.disable!
    job_args = {
      subscription_id: window.subscription_id,
      event_id: "evt_paused",
      actor_type: "User",
      actor_id: @user.id.to_s
    }
    RecordingStudioMcp::EventDeliveryWindow.absorb(**job_args)
    posts = stub_successful_posts do
      RecordingStudioMcp::DeliverEventWebhookJob.perform_now(**job_args)
    end
    assert_equal 0, posts.size

    posts = stub_successful_posts do
      RecordingStudioMcp::EventDeliverySwitch.enable!
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current)
    end
    assert_equal 1, posts.size
  end

  test "a retried job does not POST a burst that already succeeded" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    headers = subscribe_headers
    created = subscribe_inbox(headers)

    posts = stub_successful_posts do
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    end
    assert_equal 1, posts.size
    subscription_id = created["id"]
    event_id = posts.last.fetch("eventId")

    posts = stub_successful_posts do
      RecordingStudioMcp::DeliverEventWebhookJob.perform_now(
        subscription_id: subscription_id,
        event_id: event_id,
        actor_type: "User",
        actor_id: @user.id.to_s
      )
    end
    assert_equal 0, posts.size
  end

  test "a stuck row followed by one new event posts once" do
    RecordingStudioMcp.configuration.event_coalesce_window = 2.seconds
    subscribe_inbox(subscribe_headers)
    RecordingStudioMcp.notify_inbox_changed(actor: @user)
    window = RecordingStudioMcp::EventDeliveryWindow.first
    assert window
    clear_enqueued_jobs
    window.update_columns(
      job_scheduled: true,
      claim_token: nil,
      claimed_at: nil,
      updated_at: 1.minute.ago
    )

    posts = stub_successful_posts do
      RecordingStudioMcp.notify_inbox_changed(actor: @user)
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: 1.minute.from_now)
    end

    assert_equal 1, posts.size
    assert_equal true, posts.last.dig("data", "changed")
    assert_operator posts.last.dig("data", "count"), :>=, 2
  end

  test "an in-flight POST is not reclaimed as stale" do
    RecordingStudioMcp.configuration.event_coalesce_window = 0.seconds
    created = subscribe_inbox(subscribe_headers)
    subscription_id = created["id"]
    actor_id = @user.id.to_s
    posts = []
    in_flight = false
    original = RecordingStudioMcp::CallbackHttp.method(:post)
    travel_during_post = method(:travel)
    http_ok = method(:ok_http_response)
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post) do |_url, body:, headers:|
      posts << JSON.parse(body)
      next http_ok.call if in_flight

      in_flight = true
      travel_during_post.call(31.seconds)
      RecordingStudioMcp::DeliverEventWebhookJob.perform_now(
        subscription_id: subscription_id,
        event_id: "evt_while_in_flight",
        actor_type: "User",
        actor_id: actor_id
      )
      http_ok.call
    end
    begin
      perform_enqueued_jobs(only: RecordingStudioMcp::DeliverEventWebhookJob, at: Time.current) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
    ensure
      RecordingStudioMcp::CallbackHttp.define_singleton_method(:post, original)
    end

    assert_equal 1, posts.size
  end

  test "a raising enqueue leaves job_scheduled false" do
    RecordingStudioMcp.configuration.event_coalesce_window = 2.seconds
    subscribe_inbox(subscribe_headers)
    boom = lambda do |*|
      raise "enqueue failed"
    end
    raiser = Object.new
    raiser.define_singleton_method(:perform_later, &boom)
    original_later = RecordingStudioMcp::DeliverEventWebhookJob.method(:perform_later)
    original_set = RecordingStudioMcp::DeliverEventWebhookJob.method(:set)
    begin
      RecordingStudioMcp::DeliverEventWebhookJob.define_singleton_method(:perform_later, &boom)
      RecordingStudioMcp::DeliverEventWebhookJob.define_singleton_method(:set) { |*| raiser }
      error = assert_raises(RuntimeError) do
        RecordingStudioMcp.notify_inbox_changed(actor: @user)
      end
      assert_equal "enqueue failed", error.message
    ensure
      RecordingStudioMcp::DeliverEventWebhookJob.define_singleton_method(:perform_later, original_later)
      RecordingStudioMcp::DeliverEventWebhookJob.define_singleton_method(:set, original_set)
    end

    window = RecordingStudioMcp::EventDeliveryWindow.first
    assert window
    assert_operator window.event_count, :>=, 1
    refute window.job_scheduled
  end

  test "several threads absorbing at once yield only one schedule" do
    RecordingStudioMcp.configuration.event_coalesce_window = 2.seconds
    created = subscribe_inbox(subscribe_headers)
    subscription_id = created["id"]
    mutex = Mutex.new
    ready = ConditionVariable.new
    waiting = 0
    results = Queue.new

    threads = 8.times.map do |index|
      Thread.new do
        mutex.synchronize do
          waiting += 1
          ready.broadcast
          ready.wait(mutex) while waiting < 8
        end
        results << RecordingStudioMcp::EventDeliveryWindow.absorb(
          subscription_id: subscription_id,
          event_id: "evt_thread_#{index}",
          actor_type: "User",
          actor_id: @user.id.to_s
        )
      end
    end
    threads.each(&:join)

    outcomes = Array.new(8) { results.pop }
    assert_equal 1, outcomes.count(:schedule), outcomes.inspect
    assert_equal 7, outcomes.count(:pending), outcomes.inspect
    window = RecordingStudioMcp::EventDeliveryWindow.find(subscription_id)
    assert_equal 8, window.event_count
    assert window.job_scheduled
  end

  private

  def capture_delivery_config
    config = RecordingStudioMcp.configuration
    {
      events_enabled: config.events_enabled,
      coalesce: config.event_coalesce_window,
      limit: config.event_deliveries_per_subscription,
      period: config.event_delivery_period
    }
  end

  def restore_delivery_config(values)
    config = RecordingStudioMcp.configuration
    config.events_enabled = values[:events_enabled]
    config.event_coalesce_window = values[:coalesce]
    config.event_deliveries_per_subscription = values[:limit]
    config.event_delivery_period = values[:period]
  end

  def subscribe_headers
    token = issue_delegated_token
    json_headers.merge(
      "Authorization" => "Bearer #{token}",
      "MCP-Protocol-Version" => "2026-07-28"
    )
  end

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

  def stub_successful_posts
    posts = []
    original = RecordingStudioMcp::CallbackHttp.method(:post)
    http_ok = method(:ok_http_response)
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post) do |_url, body:, headers:|
      posts << JSON.parse(body)
      http_ok.call
    end
    yield
    posts
  ensure
    RecordingStudioMcp::CallbackHttp.define_singleton_method(:post, original)
  end

  def ok_http_response
    result = Net::HTTPOK.new("1.1", "200", "OK")
    result.instance_variable_set(:@read, true)
    result.define_singleton_method(:body) { "{}" }
    result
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

  def issue_delegated_token
    issue_token(user: @user, oauth_client: @oauth_client, access_recording: @access_recording)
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
