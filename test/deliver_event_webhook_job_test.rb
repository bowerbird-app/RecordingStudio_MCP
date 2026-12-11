# frozen_string_literal: true

require "test_helper"
require "logger"
require "active_job"

unless RecordingStudioMcp.const_defined?(:EventSubscription)
  RecordingStudioMcp.const_set(
    :EventSubscription,
    Class.new do
      def self.find_by(**)
        nil
      end
    end
  )
end
unless RecordingStudioMcp.const_defined?(:EventDeliveryWindow)
  RecordingStudioMcp.const_set(
    :EventDeliveryWindow,
    Class.new do
      def self.table_available?
        false
      end

      def self.discard_pending(*)
        nil
      end

      def self.take_for_job(*)
        :legacy
      end

      def self.unschedule(*)
        nil
      end
    end
  )
end
unless RecordingStudioMcp::EventDeliveryWindow.const_defined?(:MAX_EVENT_IDS)
  RecordingStudioMcp::EventDeliveryWindow.const_set(:MAX_EVENT_IDS, 20)
end
require File.expand_path("../app/jobs/recording_studio_mcp/deliver_event_webhook_job", __dir__)

class DeliverEventWebhookJobTest < Minitest::Test
  FakeSubscription = Struct.new(
    :id, :status, :expires_at, :failure_message, :failure_count, :last_error, :event_name,
    keyword_init: true
  ) do
    def active?
      status == "active" && (expires_at.nil? || expires_at > Time.now)
    end

    def past_ttl?
      expires_at.present? && expires_at <= Time.now
    end

    def expire!(message: "expired")
      self.status = "expired"
      self.last_error = message
    end

    def record_failure!(message:, inactive: false)
      self.failure_count = failure_count.to_i + 1
      self.failure_message = message
      self.last_error = message
      self.status = "inactive" if inactive
    end
  end

  def test_inbox_job_posts_when_accessible_allows_even_if_grant_authorized_refuses
    subscription = active_subscription
    posted = false
    person = Object.new
    person.define_singleton_method(:id) { "person-1" }
    job = RecordingStudioMcp::DeliverEventWebhookJob.new
    job.define_singleton_method(:inbox_actor) { |*| person }

    RecordingStudioMcp::EventSubscription.stub(:find_by, subscription) do
      RecordingStudioMcp::WebhookDispatch.stub(:inbox_actor_match?, true) do
        RecordingStudioMcp::WebhookDispatch.stub(:access_grant_for, owner_refusing_grant) do
          RecordingStudioAccessible.stub(:authorized?, true) do
            RecordingStudioMcp::WebhookDelivery.stub(:call, ->(**) { posted = true }) do
              job.perform(
                subscription_id: "sub_inbox",
                event_id: "evt_inbox",
                actor_type: "User",
                actor_id: "person-1"
              )
            end
          end
        end
      end
    end

    assert posted
    assert_nil subscription.last_error
    assert_equal 0, subscription.failure_count.to_i
  end

  def test_inbox_job_records_a_skip_when_actor_cannot_be_loaded
    subscription = active_subscription
    posted = false
    log = StringIO.new

    RecordingStudioMcp::EventSubscription.stub(:find_by, subscription) do
      Rails.stub(:logger, Logger.new(log)) do
        RecordingStudioMcp::WebhookDelivery.stub(:call, ->(**) { posted = true }) do
          RecordingStudioMcp::DeliverEventWebhookJob.perform_now(
            subscription_id: "sub_inbox",
            event_id: "evt_inbox"
          )
        end
      end
    end

    refute posted
    assert_equal "inbox actor missing", subscription.last_error
    assert_equal 1, subscription.failure_count
    assert_includes log.string, "inbox actor missing"
    refute_includes log.string, "whsec_"
  end

  def test_job_marks_past_ttl_subscriptions_expired
    subscription = FakeSubscription.new(
      id: "sub_old",
      status: "active",
      expires_at: Time.now - 60,
      event_name: "inbox.changed",
      failure_count: 0
    )
    posted = false
    log = StringIO.new

    RecordingStudioMcp::EventSubscription.stub(:find_by, subscription) do
      Rails.stub(:logger, Logger.new(log)) do
        RecordingStudioMcp::WebhookDelivery.stub(:call, ->(**) { posted = true }) do
          RecordingStudioMcp::DeliverEventWebhookJob.perform_now(
            subscription_id: "sub_old",
            event_id: "evt_old"
          )
        end
      end
    end

    refute posted
    assert_equal "expired", subscription.status
    assert_equal "expired", subscription.last_error
    assert_equal 0, subscription.failure_count.to_i
    assert_includes log.string, "expired"
  end

  private

  def active_subscription
    FakeSubscription.new(
      id: "sub_inbox",
      status: "active",
      expires_at: Time.now + 3_600,
      event_name: "inbox.changed",
      failure_count: 0
    )
  end

  def owner_refusing_grant
    grant = Object.new
    grant.define_singleton_method(:authorized?) { |**| false }
    grant.define_singleton_method(:credential) { nil }
    recording = Object.new
    recording.define_singleton_method(:id) { "rec-1" }
    grant.define_singleton_method(:root_recording) { recording }
    kept = Object.new
    kept.define_singleton_method(:kept?) { true }
    grant.define_singleton_method(:access_recording) { kept }
    grant
  end
end
