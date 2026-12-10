# frozen_string_literal: true

require "test_helper"
require "logger"
require "stringio"
require "rake"

class PostgresBusTest < Minitest::Test
  def setup
    @previous_start_env = ENV.fetch(RecordingStudioMcp::PostgresBus::START_ENV, nil)
    RecordingStudioMcp::PostgresBus.stop!
  end

  def teardown
    RecordingStudioMcp::PostgresBus.stop!
    if @previous_start_env.nil?
      ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)
    else
      ENV[RecordingStudioMcp::PostgresBus::START_ENV] = @previous_start_env
    end
  end

  def test_enabled_is_false_when_not_connected
    ActiveRecord::Base.stub(:connected?, false) do
      refute RecordingStudioMcp::PostgresBus.enabled?
    end
  end

  def test_enabled_is_false_when_the_adapter_check_raises
    ActiveRecord::Base.stub(:connected?, true) do
      ActiveRecord::Base.stub(:connection, -> { raise "gone" }) do
        refute RecordingStudioMcp::PostgresBus.enabled?
      end
    end
  end

  def test_enabled_is_false_when_active_record_is_missing
    RecordingStudioMcp::PostgresBus.stub(:enabled?, false) do
      refute RecordingStudioMcp::PostgresBus.enabled?
    end
  end

  def test_publish_notifies_the_channel
    executed = []
    connection = Object.new
    connection.define_singleton_method(:quote) { |value| "'#{value}'" }
    connection.define_singleton_method(:execute) { |sql| executed << sql }

    ActiveRecord::Base.stub(:connection, connection) do
      RecordingStudioMcp::PostgresBus.publish(event_name: "recording updated", recording_id: 9)
    end

    assert_includes executed.first, "NOTIFY #{RecordingStudioMcp::PostgresBus::CHANNEL}"
    assert_includes executed.first, "recording updated"
  end

  def test_start_allowed_is_false_under_rake_without_flag
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)
    rake_app = Object.new
    rake_app.define_singleton_method(:top_level_tasks) { ["db:migrate"] }

    RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
      RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
        Rake.stub(:application, rake_app) do
          refute RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  end

  def test_start_allowed_is_false_under_console_without_flag
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    RecordingStudioMcp::PostgresBus.stub(:rails_console?, true) do
      RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
        RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
          refute RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  end

  def test_start_allowed_is_false_when_runner_command_is_defined
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
      RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
        RecordingStudioMcp::PostgresBus.stub(:rails_runner?, true) do
          refute RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  end

  def test_rails_runner_detects_command_constant_not_argv
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)
    previous_argv = ARGV.dup
    ARGV.replace([])

    with_runner_command_defined do
      RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
        RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
          refute RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  ensure
    ARGV.replace(previous_argv)
  end

  def test_start_allowed_is_true_when_env_flag_is_set
    ENV[RecordingStudioMcp::PostgresBus::START_ENV] = "1"

    RecordingStudioMcp::PostgresBus.stub(:rails_console?, true) do
      RecordingStudioMcp::PostgresBus.stub(:rake_task?, true) do
        RecordingStudioMcp::PostgresBus.stub(:rails_runner?, true) do
          assert RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  end

  def test_start_allowed_is_false_when_env_flag_disables
    ENV[RecordingStudioMcp::PostgresBus::START_ENV] = "0"

    RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
      RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
        RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
          refute RecordingStudioMcp::PostgresBus.start_allowed?
        end
      end
    end
  end

  def test_start_allowed_is_false_when_events_and_notifications_are_off
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    with_events_enabled(false) do
      hide_notifications do
        RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
          RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
            RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
              refute RecordingStudioMcp::PostgresBus.needed?
              refute RecordingStudioMcp::PostgresBus.start_allowed?
              RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
                RecordingStudioMcp::PostgresBus.start!
                refute RecordingStudioMcp::PostgresBus.listening?
              end
            end
          end
        end
      end
    end
  end

  def test_start_allowed_is_true_when_events_enabled
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    with_events_enabled(true) do
      hide_notifications do
        RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
          RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
            RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
              assert RecordingStudioMcp::PostgresBus.needed?
              assert RecordingStudioMcp::PostgresBus.start_allowed?
            end
          end
        end
      end
    end
  end

  def test_start_allowed_is_true_when_notifications_are_present
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    with_events_enabled(false) do
      with_notifications_constant do
        RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
          RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
            RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
              assert RecordingStudioMcp::PostgresBus.needed?
              assert RecordingStudioMcp::PostgresBus.start_allowed?
            end
          end
        end
      end
    end
  end

  def test_listen_pg_params_maps_ar_config_to_libpq
    db_config = Object.new
    db_config.define_singleton_method(:configuration_hash) do
      {
        adapter: "postgresql",
        username: "app",
        database: "app_test",
        sslmode: "require",
        sslrootcert: "/certs/root.pem",
        pool: 5,
        variables: { statement_timeout: 5000 }
      }
    end
    defaults = { user: nil, dbname: nil, sslmode: nil, sslrootcert: nil, host: nil }

    run = lambda do
      ActiveRecord::Base.stub(:connection_db_config, db_config) do
        params = RecordingStudioMcp::PostgresBus.send(:listen_pg_params)
        assert_equal "app", params[:user]
        assert_equal "app_test", params[:dbname]
        assert_equal "require", params[:sslmode]
        assert_equal "/certs/root.pem", params[:sslrootcert]
        refute params.key?(:adapter)
        refute params.key?(:pool)
        refute params.key?(:variables)
        refute params.key?(:username)
        refute params.key?(:database)
      end
    end

    if defined?(PG::Connection)
      PG::Connection.stub(:conndefaults_hash, defaults, &run)
    else
      connection_class = Module.new
      connection_class.define_singleton_method(:conndefaults_hash) { defaults }
      pg_mod = Module.new
      pg_mod.const_set(:Connection, connection_class)
      Object.const_set(:PG, pg_mod)
      begin
        run.call
      ensure
        Object.send(:remove_const, :PG)
      end
    end
  end

  def test_env_flag_forces_start_when_events_and_notifications_are_off
    ENV[RecordingStudioMcp::PostgresBus::START_ENV] = "1"

    with_events_enabled(false) do
      hide_notifications do
        RecordingStudioMcp::PostgresBus.stub(:rails_console?, true) do
          RecordingStudioMcp::PostgresBus.stub(:rake_task?, true) do
            RecordingStudioMcp::PostgresBus.stub(:rails_runner?, true) do
              refute RecordingStudioMcp::PostgresBus.needed?
              assert RecordingStudioMcp::PostgresBus.start_allowed?
            end
          end
        end
      end
    end
  end

  def test_start_allowed_is_true_for_server_like_process
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)

    with_events_enabled(true) do
      RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
        RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
          RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
            assert RecordingStudioMcp::PostgresBus.start_allowed?
          end
        end
      end
    end
  end

  def test_starts_under_rails_server_process
    ENV.delete(RecordingStudioMcp::PostgresBus::START_ENV)
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection.define_singleton_method(:disconnect!) {}

    with_events_enabled(true) do
      with_rails_server_defined do
        RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
          RecordingStudioMcp::PostgresBus.stub(:rails_console?, false) do
            RecordingStudioMcp::PostgresBus.stub(:rake_task?, false) do
              RecordingStudioMcp::PostgresBus.stub(:rails_runner?, false) do
                RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
                  RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, -> { listen_connection }) do
                    assert RecordingStudioMcp::PostgresBus.start_allowed?
                    assert Rails.const_defined?(:Server)
                    RecordingStudioMcp::PostgresBus.start!
                    assert RecordingStudioMcp::PostgresBus.listening?
                    RecordingStudioMcp::PostgresBus.stop!
                  end
                end
              end
            end
          end
        end
      end
    end

    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_start_is_a_noop_when_not_allowed
    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, false) do
        RecordingStudioMcp::PostgresBus.start!
        refute RecordingStudioMcp::PostgresBus.listening?
      end
    end
  end

  def test_start_waits_until_listen_is_ready
    listened = Queue.new
    checkout_gate = Queue.new
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) do |sql|
      listened << sql if sql.to_s.start_with?("LISTEN")
    end
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection.define_singleton_method(:disconnect!) {}

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, lambda {
            checkout_gate.pop
            listen_connection
          }) do
            starter = Thread.new { RecordingStudioMcp::PostgresBus.start! }
            sleep 0.05
            refute RecordingStudioMcp::PostgresBus.listening?
            checkout_gate << true
            refute_nil starter.join(1)
            assert_equal "LISTEN #{RecordingStudioMcp::PostgresBus::CHANNEL}", listened.pop
            assert RecordingStudioMcp::PostgresBus.listening?
            RecordingStudioMcp::PostgresBus.stop!
          end
        end
      end
    end

    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_start_listens_then_stop_releases_the_connection_once
    payloads = []
    raw = Object.new
    calls = 0
    raw.define_singleton_method(:wait_for_notify) do |*_args, &block|
      calls += 1
      if calls == 1
        block&.call("recording_studio_mcp_events", 1, { "event" => "recording updated", "id" => "9" }.to_json)
      else
        sleep 0.05
      end
    end
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    released = []
    listen_connection.define_singleton_method(:disconnect!) { released << listen_connection }

    RecordingStudioMcp::Notifier.stub(:deliver_local, ->(**kwargs) { payloads << kwargs }) do
      RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
        RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
          RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
            RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, -> { listen_connection }) do
              RecordingStudioMcp::PostgresBus.start!
              sleep 0.15
              RecordingStudioMcp::PostgresBus.stop!
            end
          end
        end
      end
    end

    assert_equal [{ event_name: "recording updated", recording_id: "9" }], payloads
    assert_equal [listen_connection], released
    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_release_is_a_noop_after_connection_already_closed
    raw = Object.new
    raw.define_singleton_method(:finished?) { true }
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    connection = Object.new
    connection.define_singleton_method(:raw_connection) { raw }
    connection.define_singleton_method(:active?) { raise IOError, "stream closed in another thread" }
    executed = []
    connection.define_singleton_method(:execute) { |sql| executed << sql }

    released = []
    connection.define_singleton_method(:disconnect!) { released << connection }

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, -> { connection }) do
            RecordingStudioMcp::PostgresBus.start!
            sleep 0.1
            RecordingStudioMcp::PostgresBus.stop!
            RecordingStudioMcp::PostgresBus.stop!
          end
        end
      end
    end

    refute_includes executed, "UNLISTEN #{RecordingStudioMcp::PostgresBus::CHANNEL}"
    assert_equal [connection], released
    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_wait_for_notify_stream_closed_logs_and_reconnects
    log_io = StringIO.new
    logger = Logger.new(log_io)
    opens = 0
    clock = 0.0
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) do |*_args|
      raise IOError, "stream closed in another thread"
    end
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { false }
    released = []
    listen_connection.define_singleton_method(:disconnect!) { released << listen_connection }

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:monotonic_now, -> { clock }) do
            RecordingStudioMcp::PostgresBus.stub(:interruptible_sleep, ->(*) { clock += 10 }) do
              RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, lambda {
                opens += 1
                listen_connection
              }) do
                Rails.stub(:logger, logger) do
                  RecordingStudioMcp::PostgresBus.start!
                  deadline = monotonic_deadline(1)
                  sleep 0.01 while opens < 3 && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
                  RecordingStudioMcp::PostgresBus.stop!
                end
              end
            end
          end
        end
      end
    end

    log = log_io.string
    assert_includes log, "LISTEN failed"
    assert_includes log, "IOError: stream closed in another thread"
    assert_includes log, "LISTEN reconnecting"
    assert_operator opens, :>=, 3
    refute RecordingStudioMcp::PostgresBus.listening?
    assert_includes released, listen_connection
  end

  def test_activerecord_errors_during_reconnect_are_recovered
    require "active_record"

    log_io = StringIO.new
    logger = Logger.new(log_io)
    opens = 0
    clock = 0.0
    waits = 0
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) do |*_args|
      waits += 1
      sleep 0.05
    end
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection.define_singleton_method(:disconnect!) {}

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:monotonic_now, -> { clock }) do
            RecordingStudioMcp::PostgresBus.stub(:interruptible_sleep, ->(*) { clock += 10 }) do
              RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, lambda {
                opens += 1
                raise ActiveRecord::ConnectionNotEstablished, "database down" if opens <= 3

                listen_connection
              }) do
                Rails.stub(:logger, logger) do
                  RecordingStudioMcp::PostgresBus.start!
                  deadline = monotonic_deadline(2)
                  sleep 0.01 while waits < 1 && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
                  assert RecordingStudioMcp::PostgresBus.listening?
                  RecordingStudioMcp::PostgresBus.stop!
                end
              end
            end
          end
        end
      end
    end

    assert_operator opens, :>=, 4
    assert_operator waits, :>=, 1
    assert_includes log_io.string, "ActiveRecord::ConnectionNotEstablished"
    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_long_outage_keeps_retrying_then_recovers
    require "active_record"

    opens = 0
    clock = 0.0
    waits = 0
    failure_count = 12
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) do |*_args|
      waits += 1
      sleep 0.05
    end
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection.define_singleton_method(:disconnect!) {}

    delays = []
    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:monotonic_now, -> { clock }) do
            RecordingStudioMcp::PostgresBus.stub(:interruptible_sleep, lambda { |delay|
              delays << delay
              clock += 10
            }) do
              RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, lambda {
                opens += 1
                raise ActiveRecord::ConnectionTimeoutError, "pool dry" if opens <= failure_count

                listen_connection
              }) do
                RecordingStudioMcp::PostgresBus.start!
                deadline = monotonic_deadline(3)
                sleep 0.01 while waits < 1 && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
                assert RecordingStudioMcp::PostgresBus.listening?,
                       "expected recovery after #{failure_count} failures (opens=#{opens}, waits=#{waits})"
                RecordingStudioMcp::PostgresBus.stop!
              end
            end
          end
        end
      end
    end

    assert_operator opens, :>, failure_count
    assert_operator delays.size, :>=, failure_count
    assert_equal RecordingStudioMcp::PostgresBus::RECONNECT_MAX_SECONDS, delays.last
    assert_operator delays.count(RecordingStudioMcp::PostgresBus::RECONNECT_MAX_SECONDS), :>=, 5
    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_stop_does_not_release_connection_when_join_times_out
    entered = Queue.new
    gate = Queue.new
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) do |*_args|
      entered << true
      gate.pop
    end

    connection = Object.new
    connection.define_singleton_method(:raw_connection) { raw }
    connection.define_singleton_method(:active?) { true }
    connection.define_singleton_method(:execute) { |_| }

    released = []
    connection.define_singleton_method(:disconnect!) { released << connection }

    log_io = StringIO.new
    logger = Logger.new(log_io)

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, -> { connection }) do
          Rails.stub(:logger, logger) do
            RecordingStudioMcp::PostgresBus.start!
            entered.pop
            RecordingStudioMcp::PostgresBus.stop!
            assert_empty released
            assert_includes log_io.string, "did not stop within"
            gate << true
            deadline = monotonic_deadline(3)
            sleep 0.01 while released.empty? && Process.clock_gettime(Process::CLOCK_MONOTONIC) < deadline
          end
        end
      end
    end

    assert_equal [connection], released
  end

  def test_listen_does_not_take_a_request_pool_connection
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection.define_singleton_method(:disconnect!) {}

    checkouts = []
    pool = Object.new
    pool.define_singleton_method(:checkout) do
      checkouts << :checkout
      listen_connection
    end
    pool.define_singleton_method(:checkin) { checkouts << :checkin }
    available_before = :unset
    available_after = :unset

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, -> { listen_connection }) do
            ActiveRecord::Base.stub(:connection_pool, pool) do
              available_before = request_pool_available(pool)
              RecordingStudioMcp::PostgresBus.start!
              assert RecordingStudioMcp::PostgresBus.listening?
              available_after = request_pool_available(pool)
              RecordingStudioMcp::PostgresBus.stop!
            end
          end
        end
      end
    end

    assert_empty checkouts
    assert_equal available_before, available_after
    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def test_running_bus_keeps_request_pool_availability
    skip "Postgres LISTEN needs a live Postgres adapter" unless RecordingStudioMcp::PostgresBus.enabled?

    pool = ActiveRecord::Base.connection_pool
    before = pool.stat
    available_before = before[:size] - before[:busy]

    RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
      RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
        RecordingStudioMcp::PostgresBus.start!
        after = pool.stat
        assert RecordingStudioMcp::PostgresBus.listening?
        assert_equal available_before, after[:size] - after[:busy]
        assert_equal before[:connections], after[:connections]
        RecordingStudioMcp::PostgresBus.stop!
      end
    end

    refute RecordingStudioMcp::PostgresBus.listening?
  end

  def with_runner_command_defined
    already = defined?(Rails) && Rails.const_defined?(:Command) &&
              Rails::Command.const_defined?(:RunnerCommand)
    return yield if already

    Rails.const_set(:Command, Module.new) unless defined?(Rails) && Rails.const_defined?(:Command)
    Rails::Command.const_set(:RunnerCommand, Class.new)
    yield
  ensure
    Rails::Command.send(:remove_const, :RunnerCommand) if !already && defined?(Rails) &&
                                                          Rails.const_defined?(:Command) &&
                                                          Rails::Command.const_defined?(:RunnerCommand)
  end

  def with_rails_server_defined
    already = defined?(Rails) && Rails.const_defined?(:Server)
    return yield if already

    Rails.const_set(:Server, Class.new)
    yield
  ensure
    Rails.send(:remove_const, :Server) if !already && defined?(Rails) && Rails.const_defined?(:Server)
  end

  def monotonic_deadline(seconds)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
  end

  def request_pool_available(pool)
    return :no_checkout unless pool.respond_to?(:stat)

    stat = pool.stat
    stat[:size] - stat[:busy]
  end

  def with_events_enabled(enabled)
    previous = RecordingStudioMcp.configuration.events_enabled
    RecordingStudioMcp.configuration.events_enabled = enabled
    yield
  ensure
    RecordingStudioMcp.configuration.events_enabled = previous
  end

  def hide_notifications
    stored = defined?(RecordingStudioNotifications) ? RecordingStudioNotifications : :absent
    Object.send(:remove_const, :RecordingStudioNotifications) if stored != :absent
    yield
  ensure
    if stored != :absent && !defined?(RecordingStudioNotifications)
      Object.const_set(:RecordingStudioNotifications, stored)
    elsif stored == :absent && defined?(RecordingStudioNotifications)
      Object.send(:remove_const, :RecordingStudioNotifications)
    end
  end

  def with_notifications_constant
    created = false
    unless defined?(RecordingStudioNotifications)
      Object.const_set(:RecordingStudioNotifications, Module.new)
      created = true
    end
    yield
  ensure
    Object.send(:remove_const, :RecordingStudioNotifications) if created && defined?(RecordingStudioNotifications)
  end
end
