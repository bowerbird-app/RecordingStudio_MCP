# frozen_string_literal: true

require "json"
require "securerandom"

module RecordingStudioMcp
  module WebhookDispatch
    MAX_BODY_BYTES = 256 * 1024

    module_function

    def enqueue(event_name:, recording_id: nil, recording: nil, actor: nil)
      return unless RecordingStudioMcp.configuration.events_enabled
      return unless ready?

      registration = RecordingStudioMcp.configuration.event_catalog.fetch(event_name)
      webhook = registration&.webhook
      return if webhook.nil?

      if Inbox.event?(event_name)
        enqueue_inbox(webhook.name, actor)
        return
      end

      loaded = recording || find_recording(recording_id)
      return if loaded.nil?
      return unless registration.matches_recording?(loaded)

      subscriptions_for(webhook.name).each do |subscription|
        enqueue_subscription(subscription, loaded)
      end
    end

    def ready?
      EventSubscription.table_available?
    rescue StandardError
      false
    end

    def subscriptions_for(event_name)
      EventSubscription.expire_past_ttl!
      EventSubscription.active.where(event_name: event_name)
    end

    def enqueue_subscription(subscription, recording)
      return unless subscription.matches_recording?(recording)

      queue_delivery(
        subscription_id: subscription.id,
        recording_id: recording.id,
        event_id: "evt_#{SecureRandom.hex(16)}"
      )
    end
    private_class_method :enqueue_subscription

    def enqueue_inbox(webhook_name, actor)
      return if actor.nil?

      subscriptions_for(webhook_name).each do |subscription|
        next unless inbox_actor_match?(subscription, actor)

        queue_delivery(
          subscription_id: subscription.id,
          event_id: "evt_#{SecureRandom.hex(16)}",
          actor_type: actor.class.name,
          actor_id: actor.id.to_s
        )
      end
    end
    private_class_method :enqueue_inbox

    def queue_delivery(subscription_id:, event_id:, recording_id: nil, actor_type: nil, actor_id: nil)
      args = {
        subscription_id: subscription_id,
        recording_id: recording_id,
        event_id: event_id,
        actor_type: actor_type,
        actor_id: actor_id
      }.compact
      window = delivery_window_class
      unless window
        enqueue_job(args, wait: 0)
        return
      end

      result = window.absorb(**args)
      case result
      when :immediate, :schedule
        wait = result == :schedule ? window.coalesce_wait : 0
        enqueue_job(args, wait: wait)
      when :paused, :pending
        nil
      else
        enqueue_job(args, wait: 0)
      end
    end

    def delivery_window_class
      RecordingStudioMcp.const_get(:EventDeliveryWindow)
    rescue NameError
      nil
    end
    private_class_method :delivery_window_class

    def enqueue_job(args, wait:)
      job = DeliverEventWebhookJob
      wait.to_i.positive? ? job.set(wait: wait).perform_later(**args) : job.perform_later(**args)
    end
    private_class_method :enqueue_job

    def body_for(subscription:, event_id:, recording_id: nil, count: nil, event_ids: nil)
      return if subscription.nil?

      if event_id.blank?
        skip!(subscription, "payload missing")
        return
      end

      body = if Inbox.webhook_event?(subscription.event_name)
               serialized_inbox_body(
                 name: subscription.event_name,
                 event_id: event_id,
                 count: count,
                 event_ids: event_ids
               )
             elsif recording_id.blank?
               skip!(subscription, "recording missing")
               return
             else
               serialized_body(name: subscription.event_name, recording_id: recording_id, event_id: event_id)
             end
      return body if body.bytesize <= MAX_BODY_BYTES

      skip!(subscription, "payload exceeds 256 KiB")
      nil
    end

    def serialized_body(name:, recording_id:, event_id:)
      JSON.generate(
        {
          "eventId" => event_id,
          "name" => name,
          "timestamp" => Time.now.utc.iso8601,
          "data" => {
            "recording_id" => recording_id.to_s,
            "uri" => Resources.uri_for(RECORDING_REF.new(recording_id))
          },
          "cursor" => nil
        }
      )
    end
    private_class_method :serialized_body

    def serialized_inbox_body(name:, event_id:, count: nil, event_ids: nil)
      ids = Array(event_ids).map(&:to_s)
      ids = [event_id.to_s] if ids.empty?
      covered = count.nil? ? ids.size : count.to_i
      covered = 1 if covered < 1
      JSON.generate(
        {
          "eventId" => event_id,
          "name" => name,
          "timestamp" => Time.now.utc.iso8601,
          "data" => {
            "changed" => true,
            "count" => covered,
            "event_ids" => ids
          },
          "cursor" => nil
        }
      )
    end
    private_class_method :serialized_inbox_body

    def delivery_allowed?(subscription:, recording_id: nil, actor: nil)
      delivery_skip_reason(subscription: subscription, recording_id: recording_id, actor: actor).nil?
    end

    def delivery_skip_reason(subscription:, recording_id: nil, actor: nil)
      return "subscription missing" if subscription.nil?
      return "expired" if subscription.respond_to?(:past_ttl?) && subscription.past_ttl?
      return "inactive" unless subscription.active?

      if subscription.respond_to?(:event_name) && Inbox.webhook_event?(subscription.event_name)
        inbox_skip_reason(subscription, actor)
      elsif recording_id.blank?
        "recording missing"
      elsif still_accessible?(subscription, RECORDING_REF.new(recording_id))
        nil
      else
        "not allowed"
      end
    end

    def skip!(subscription, reason)
      log_skip(subscription, reason)
      return if subscription.nil?
      return if ["inactive", "subscription missing"].include?(reason)
      return subscription.expire!(message: reason) if reason == "expired" && subscription.respond_to?(:expire!)

      subscription.record_failure!(message: reason) if subscription.respond_to?(:record_failure!)
    end

    def log_skip(subscription, reason)
      return unless defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger

      id = subscription.respond_to?(:id) ? subscription.id : nil
      Rails.logger.info("[RecordingStudioMcp::WebhookDispatch] skipped delivery subscription=#{id} reason=#{reason}")
    end
    private_class_method :log_skip

    def still_accessible?(subscription, recording)
      grant = access_grant_for(subscription)
      return false if grant.nil?
      return false unless Resources.accessible?(grant, Resources.uri_for(recording))
      return false unless live_grant?(grant)

      true
    end

    def live_grant?(grant)
      access_recording = grant.access_recording
      return false if access_recording.nil?
      return access_recording.kept? if access_recording.respond_to?(:kept?)
      return false if access_recording.respond_to?(:trashed_at) && access_recording.trashed_at.present?

      true
    end
    private_class_method :live_grant?

    RECORDING_REF = Struct.new(:id)
    private_constant :RECORDING_REF

    def access_grant_for(subscription)
      client = principal_for(subscription)
      access_recording = access_recording_for(subscription)
      return if client.nil? || access_recording.nil?
      return unless defined?(RecordingStudioApi::AccessGrant)

      RecordingStudioApi::AccessGrant.new(
        api_client: client,
        credential: nil,
        access_recording: access_recording,
        root_recording: access_recording.root_recording
      )
    end
    private_class_method :access_grant_for

    def inbox_actor_match?(subscription, actor)
      Inbox.same_actor?(subscription_actor(subscription), actor)
    end
    private_class_method :inbox_actor_match?

    def inbox_skip_reason(subscription, actor)
      return "inbox actor missing" if actor.nil?
      return "inbox actor mismatch" unless inbox_actor_match?(subscription, actor)

      grant = access_grant_for(subscription)
      return "grant missing" if grant.nil?
      return "grant gone" unless live_grant?(grant)
      return if Inbox.actor_may_watch?(grant, actor)

      "not allowed"
    end
    private_class_method :inbox_skip_reason

    def subscription_actor(subscription)
      args = (subscription.arguments || {}).stringify_keys
      type_name = args["actor_type"]
      id = args["actor_id"]
      return if type_name.blank? || id.blank?

      type_name.constantize.find_by(id: id)
    rescue NameError, ArgumentError
      nil
    end
    private_class_method :subscription_actor

    def principal_for(subscription)
      id = subscription.owner_principal_id
      oauth_principal(id) || api_client_principal(id)
    end
    private_class_method :principal_for

    def oauth_principal(id)
      return unless defined?(RecordingStudioOauth::OauthClient)

      RecordingStudioOauth::OauthClient.find_by(id: id)
    end
    private_class_method :oauth_principal

    def api_client_principal(id)
      return unless defined?(RecordingStudioApi::ApiClient)

      RecordingStudioApi::ApiClient.find_by(id: id)
    end
    private_class_method :api_client_principal

    def access_recording_for(subscription)
      return unless defined?(RecordingStudio::Recording)
      return if subscription.access_recording_id.blank?

      RecordingStudio::Recording.find_by(id: subscription.access_recording_id)
    end
    private_class_method :access_recording_for

    def find_recording(recording_id)
      return unless defined?(RecordingStudio::Recording)

      RecordingStudio::Recording.find_by(id: recording_id)
    end
    private_class_method :find_recording
  end
end
