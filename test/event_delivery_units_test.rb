# frozen_string_literal: true

require "test_helper"

unless RecordingStudioMcp.const_defined?(:EventDeliveryWindow)
  window_class = Class.new do
    def self.table_available?
      false
    end

    def self.coalesce_wait
      0
    end

    def self.take_for_job(*)
      :legacy
    end

    def self.unschedule(*)
      nil
    end
  end
  window_class.const_set(:MAX_EVENT_IDS, 20)
  RecordingStudioMcp.const_set(:EventDeliveryWindow, window_class)
end
unless RecordingStudioMcp::EventDeliveryWindow.const_defined?(:MAX_EVENT_IDS)
  RecordingStudioMcp::EventDeliveryWindow.const_set(:MAX_EVENT_IDS, 20)
end
unless RecordingStudioMcp.const_defined?(:EventDeliverySetting)
  RecordingStudioMcp.const_set(
    :EventDeliverySetting,
    Module.new do
      def self.deliveries_enabled?
        true
      end

      def self.table_available?
        false
      end

      def self.disable!; end

      def self.enable!; end
    end
  )
end

class EventDeliveryUnitsTest < Minitest::Test
  FakeRow = Struct.new(
    :subscription_id, :event_count, :event_ids, :latest_event_id, :recording_id,
    :actor_type, :actor_id, :job_scheduled, :claim_token, :claimed_at,
    :snapshot_count, :snapshot_latest_event_id, :snapshot_event_ids,
    :rate_period_started_at, :rate_delivery_count, :updated_at,
    keyword_init: true
  ) do
    def save!
      self
    end

    def update!(attrs)
      attrs.each { |key, value| send(:"#{key}=", value) }
      self
    end

    def with_lock
      yield
    end
  end

  class ReloadingRow < FakeRow
    def initialize(store)
      @store = store
      super(**store.slice(*FakeRow.members))
    end

    def with_lock
      copy_from_store
      yield
    end

    def save!
      FakeRow.members.each { |key| @store[key] = send(key) }
      self
    end

    private

    def copy_from_store
      FakeRow.members.each do |key|
        send(:"#{key}=", @store[key]) if @store.key?(key)
      end
    end
  end

  def test_rate_cap_waits_inside_a_full_period
    row = FakeRow.new(rate_period_started_at: Time.current, rate_delivery_count: 1)
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 1
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute

    wait = RecordingStudioMcp::EventDelivery::RateCap.new(row).wait

    assert wait
    assert_operator wait, :>, 0
  ensure
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute
  end

  def test_rate_cap_is_unlimited_when_the_limit_is_zero
    row = FakeRow.new(rate_period_started_at: Time.current, rate_delivery_count: 99)
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 0

    assert_nil RecordingStudioMcp::EventDelivery::RateCap.new(row).wait
  ensure
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
  end

  def test_claim_pending_when_there_is_no_live_claim
    row = FakeRow.new(event_count: 2, claim_token: nil, claimed_at: nil)
    claim = RecordingStudioMcp::EventDelivery::Claim.new(row)

    assert claim.pending?
    refute claim.live?
  end

  def test_claim_stale_token_is_not_live
    row = FakeRow.new(
      event_count: 1,
      claim_token: "tok",
      claimed_at: (RecordingStudioMcp::EventDelivery::Claim::STALE + 1.second).ago
    )
    claim = RecordingStudioMcp::EventDelivery::Claim.new(row)

    assert claim.stale?
    refute claim.live?
    assert claim.pending?
  end

  def test_claim_younger_than_stale_is_not_taken_again
    row = FakeRow.new(
      event_count: 1,
      claim_token: "tok",
      claimed_at: 31.seconds.ago
    )
    claim = RecordingStudioMcp::EventDelivery::Claim.new(row)

    refute claim.stale?
    assert claim.live?
    refute claim.pending?
    assert_equal :empty, claim.take
  end

  def test_claim_stale_outlasts_a_full_http_post
    worst = RecordingStudioMcp::CallbackHttp::TIMEOUT * 3

    assert_operator RecordingStudioMcp::EventDelivery::Claim::STALE, :>, worst.seconds
  end

  def test_enqueue_dispatches_schedule_with_the_coalesce_wait
    waits = []
    window = RecordingStudioMcp::EventDeliveryWindow
    window.define_singleton_method(:coalesce_wait) { 2 }
    RecordingStudioMcp::EventDelivery::Enqueue.stub(:perform, ->(_args, wait:) { waits << wait }) do
      RecordingStudioMcp::EventDelivery::Enqueue.send(:dispatch, :schedule, { subscription_id: "s" })
      RecordingStudioMcp::EventDelivery::Enqueue.send(:dispatch, :pending, { subscription_id: "s" })
      RecordingStudioMcp::EventDelivery::Enqueue.send(:dispatch, :immediate, { subscription_id: "s" })
    end

    assert_equal [2, 0], waits
  end

  def test_job_run_posts_legacy_when_the_window_table_is_missing
    posted = []
    subscription = Object.new
    args = { subscription_id: "s", event_id: "e", recording_id: "r" }
    run = RecordingStudioMcp::EventDelivery::JobRun.new(subscription, args)
    RecordingStudioMcp::EventDeliveryWindow.stub(:table_available?, false) do
      run.stub(:post, ->(recording_id, event_id, **) { posted << [recording_id, event_id] }) do
        run.run
      end
    end

    assert_equal [%w[r e]], posted
  end

  def test_rate_cap_bump_starts_a_new_period
    row = FakeRow.new(rate_period_started_at: nil, rate_delivery_count: 0)
    RecordingStudioMcp::EventDelivery::RateCap.new(row).bump!

    assert_equal 1, row.rate_delivery_count
    assert row.rate_period_started_at
  end

  def test_claim_take_is_empty_without_events
    row = FakeRow.new(event_count: 0, claim_token: nil, claimed_at: nil)

    assert_equal :empty, RecordingStudioMcp::EventDelivery::Claim.new(row).take
  end

  def test_claim_take_is_paused_when_the_switch_is_off
    row = FakeRow.new(event_count: 1, claim_token: nil, claimed_at: nil)
    RecordingStudioMcp::EventDeliverySetting.stub(:deliveries_enabled?, false) do
      assert_equal :paused, RecordingStudioMcp::EventDelivery::Claim.new(row).take
    end
  end

  def test_claim_apply_and_mark_posted_clears_the_burst
    row = FakeRow.new(
      event_count: 2,
      event_ids: %w[a b],
      latest_event_id: "b",
      claim_token: nil,
      claimed_at: nil,
      snapshot_count: 0,
      rate_period_started_at: nil,
      rate_delivery_count: 0,
      job_scheduled: true
    )
    claim = RecordingStudioMcp::EventDelivery::Claim.new(row)
    RecordingStudioMcp::EventDeliverySetting.stub(:deliveries_enabled?, true) do
      taken = claim.take
      assert_equal row, taken
      assert row.claim_token
      assert_equal 2, row.snapshot_count
    end
    extra = claim.mark_posted!
    assert_equal 0, extra
    assert_nil row.claim_token
    assert_equal 0, row.event_count
    refute row.job_scheduled
  end

  def test_mark_posted_keeps_events_absorbed_after_the_claim
    store = {
      event_count: 1,
      event_ids: %w[a],
      latest_event_id: "a",
      claim_token: nil,
      claimed_at: nil,
      snapshot_count: 0,
      snapshot_event_ids: [],
      rate_period_started_at: nil,
      rate_delivery_count: 0,
      job_scheduled: true
    }
    row = ReloadingRow.new(store)
    claim = RecordingStudioMcp::EventDelivery::Claim.new(row)
    RecordingStudioMcp::EventDeliverySetting.stub(:deliveries_enabled?, true) do
      RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
      taken = claim.take
      assert_equal row, taken
    end
    store[:event_count] = 2
    store[:event_ids] = %w[a b]
    store[:latest_event_id] = "b"

    extra = claim.mark_posted!

    assert_equal 1, extra
    assert_equal 1, store[:event_count]
    assert_equal %w[b], store[:event_ids]
    assert store[:job_scheduled]
    assert_nil store[:claim_token]
  ensure
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
  end

  def test_rate_limited_take_keeps_pending_events_and_stays_scheduled
    row = FakeRow.new(
      event_count: 2,
      event_ids: %w[c d],
      claim_token: nil,
      claimed_at: nil,
      job_scheduled: false,
      rate_period_started_at: Time.current,
      rate_delivery_count: 12
    )
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute
    taken = nil
    RecordingStudioMcp::EventDeliverySetting.stub(:deliveries_enabled?, true) do
      taken = RecordingStudioMcp::EventDelivery::Claim.new(row).take
    end

    assert_equal :defer, taken.first
    assert_operator taken.last, :>, 0
    assert_equal 2, row.event_count
    assert_equal %w[c d], row.event_ids
    assert row.job_scheduled
    assert_nil row.claim_token
  ensure
    RecordingStudioMcp.configuration.event_deliveries_per_subscription = 12
    RecordingStudioMcp.configuration.event_delivery_period = 1.minute
  end

  def test_claim_release_clears_a_token
    row = FakeRow.new(claim_token: "tok", claimed_at: Time.current)
    RecordingStudioMcp::EventDelivery::Claim.new(row).release!

    assert_nil row.claim_token
    assert_nil row.claimed_at
  end

  def test_enqueue_posts_immediately_when_the_window_table_is_missing
    posted = []
    RecordingStudioMcp::EventDeliveryWindow.define_singleton_method(:table_available?) { false }
    RecordingStudioMcp::EventDelivery::Enqueue.stub(:perform, ->(args, wait:) { posted << [args, wait] }) do
      RecordingStudioMcp::EventDelivery::Enqueue.call(subscription_id: "s", event_id: "e")
    end

    assert_equal 1, posted.size
    assert_equal 0, posted.first.last
  end

  def test_window_store_recoverable_row_skips_live_claims
    store = Class.new do
      extend RecordingStudioMcp::EventDelivery::WindowStore

      def self.coalesce_wait
        2
      end
    end
    live = FakeRow.new(
      event_count: 1,
      job_scheduled: true,
      claim_token: "tok",
      claimed_at: Time.current,
      updated_at: 1.minute.ago
    )
    pending = FakeRow.new(
      event_count: 1,
      job_scheduled: false,
      claim_token: nil,
      claimed_at: nil,
      updated_at: Time.current
    )

    refute store.recoverable_row?(live)
    assert store.recoverable_row?(pending)
  end

  def test_job_run_unschedules_when_paused
    unscheduled = []
    subscription = Object.new
    subscription.define_singleton_method(:id) { "s" }
    run = RecordingStudioMcp::EventDelivery::JobRun.new(subscription, { subscription_id: "s", event_id: "e" })
    RecordingStudioMcp::EventDeliveryWindow.stub(:table_available?, true) do
      RecordingStudioMcp::EventDeliveryWindow.stub(:take_for_job, :paused) do
        RecordingStudioMcp::EventDeliveryWindow.stub(:unschedule, ->(id) { unscheduled << id }) do
          run.run
        end
      end
    end

    assert_equal ["s"], unscheduled
  end

  def test_switch_enable_delegates_to_the_settings_row
    enabled = false
    RecordingStudioMcp::EventDeliverySetting.stub(:enable!, -> { enabled = true }) do
      RecordingStudioMcp::EventDeliverySwitch.enable!
    end

    assert enabled
  end

  def test_job_run_defers_when_take_returns_a_wait
    deferred = []
    subscription = Object.new
    subscription.define_singleton_method(:id) { "s" }
    args = { subscription_id: "s", event_id: "e" }
    run = RecordingStudioMcp::EventDelivery::JobRun.new(subscription, args)
    RecordingStudioMcp::EventDeliveryWindow.stub(:table_available?, true) do
      RecordingStudioMcp::EventDeliveryWindow.stub(:take_for_job, [:defer, 5]) do
        run.stub(:defer, ->(wait) { deferred << wait }) do
          run.run
        end
      end
    end

    assert_equal [5], deferred
  end
end
