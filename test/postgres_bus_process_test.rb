# frozen_string_literal: true

require "test_helper"
require "open3"
require "fileutils"

# Subprocess checks (unstubbed): real bin/rails runner, rake, and console in
# the dummy app must not start PostgresBus (unless the env flag forces it).
# In-process checks: a forked child must not finish the listen connection
# the parent still holds.
class PostgresBusProcessTest < Minitest::Test
  DUMMY_ROOT = File.expand_path("dummy", __dir__)
  PROBE_LINE = /PROBE allowed=(true|false) listening=(true|false) enabled=(true|false)/

  def teardown
    RecordingStudioMcp::PostgresBus.stop!
  end

  def test_rails_runner_does_not_start_postgres_bus
    code = [
      'ActiveRecord::Base.connection.select_value("SELECT 1")',
      "RecordingStudioMcp::PostgresBus.start!",
      "bus = RecordingStudioMcp::PostgresBus",
      'puts "PROBE allowed=#{bus.start_allowed?} listening=#{bus.listening?} enabled=#{bus.enabled?}"',
      'puts "RUNNER_DEFINED=#{defined?(Rails::Command::RunnerCommand).inspect}"'
    ].join("; ")

    stdout, status = run_dummy("bin/rails", "runner", code)

    assert status.success?, stdout
    assert_includes stdout, 'RUNNER_DEFINED="constant"'
    assert_probe stdout, allowed: false, listening: false, enabled: true
  end

  def test_rake_task_does_not_start_postgres_bus
    rake_file = File.join(DUMMY_ROOT, "lib/tasks/postgres_bus_process_probe.rake")
    FileUtils.mkdir_p(File.dirname(rake_file))
    File.write(rake_file, <<~RAKE)
      # frozen_string_literal: true

      task postgres_bus_process_probe: :environment do
        ActiveRecord::Base.connection.select_value("SELECT 1")
        RecordingStudioMcp::PostgresBus.start!
        bus = RecordingStudioMcp::PostgresBus
        puts "PROBE allowed=\#{bus.start_allowed?} listening=\#{bus.listening?} enabled=\#{bus.enabled?}"
        puts "RAKE_TASKS=\#{Rake.application.top_level_tasks.inspect}"
      end
    RAKE

    stdout, status = run_dummy("bin/rake", "postgres_bus_process_probe")

    assert status.success?, stdout
    assert_match(/RAKE_TASKS=\[.*postgres_bus_process_probe.*\]/, stdout)
    assert_probe stdout, allowed: false, listening: false, enabled: true
  ensure
    FileUtils.rm_f(rake_file) if defined?(rake_file) && rake_file
  end

  def test_rails_console_does_not_start_postgres_bus
    script = <<~RUBY
      ActiveRecord::Base.connection.select_value("SELECT 1")
      RecordingStudioMcp::PostgresBus.start!
      bus = RecordingStudioMcp::PostgresBus
      puts "PROBE allowed=\#{bus.start_allowed?} listening=\#{bus.listening?} enabled=\#{bus.enabled?}"
      puts "CONSOLE=\#{Rails.const_defined?(:Console)}"
      exit
    RUBY

    stdout, status = run_dummy("bin/rails", "console", stdin_data: script)

    assert status.success?, stdout
    assert_includes stdout, "CONSOLE=true"
    assert_probe stdout, allowed: false, listening: false, enabled: true
  end

  def test_owner_process_exit_stops_postgres_bus
    script = File.join(DUMMY_ROOT, "tmp/postgres_bus_owner_exit_probe.rb")
    FileUtils.mkdir_p(File.dirname(script))
    File.write(script, <<~RUBY)
      # frozen_string_literal: true

      ENV["RAILS_ENV"] ||= "test"
      require "rails"
      Rails.const_set(:Server, Class.new) unless Rails.const_defined?(:Server)
      require_relative "../config/application"

      bus = RecordingStudioMcp::PostgresBus
      at_exit { puts "PROBE listening=\#{bus.listening?}" }
      Rails.application.initialize!
      ActiveRecord::Base.connection.select_value("SELECT 1")
      bus.start!
      puts "PROBE started=\#{bus.listening?} pid=\#{Process.pid}"
    RUBY

    stdout, status = run_dummy("ruby", script)

    assert status.success?, stdout
    assert_includes stdout, "PROBE started=true"
    assert_includes stdout, "PROBE listening=false"
  ensure
    FileUtils.rm_f(script) if defined?(script) && script
  end

  def test_forked_child_exit_does_not_check_in_parent_listen_connection
    reader, writer = IO.pipe
    writer.sync = true

    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) { |_| }
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }

    checked_out = Queue.new
    listen_connection.define_singleton_method(:disconnect!) { writer.write("disconnect\n") }

    RecordingStudioMcp::PostgresBus.stub(:enabled?, true) do
      RecordingStudioMcp::PostgresBus.stub(:start_allowed?, true) do
        RecordingStudioMcp::PostgresBus.stub(:wake_listen_loop, nil) do
          RecordingStudioMcp::PostgresBus.stub(:open_listen_connection, lambda {
            checked_out << true
            listen_connection
          }) do
            RecordingStudioMcp::PostgresBus.start!
            checked_out.pop
            assert RecordingStudioMcp::PostgresBus.listening?

            pid = fork { exit }
            Process.wait(pid)

            assert RecordingStudioMcp::PostgresBus.listening?
            refute reader.wait_readable(0.3),
                   "forked child at_exit must not release the listen connection"
            RecordingStudioMcp::PostgresBus.stop!
          end
        end
      end
    end
  ensure
    writer.close unless writer.nil? || writer.closed?
    reader.close unless reader.nil? || reader.closed?
  end

  def test_forked_child_exit_leaves_parent_listen_socket_ok
    skip "fork is not available on this platform" unless Process.respond_to?(:fork)

    script = File.join(DUMMY_ROOT, "tmp/postgres_bus_fork_listen_probe.rb")
    FileUtils.mkdir_p(File.dirname(script))
    File.write(script, <<~RUBY)
      # frozen_string_literal: true

      ENV["RAILS_ENV"] ||= "test"
      require "rails"
      Rails.const_set(:Server, Class.new) unless Rails.const_defined?(:Server)
      require_relative "../config/environment"

      unless Process.respond_to?(:fork)
        puts "PROBE skip=fork"
        exit 0
      end

      bus = RecordingStudioMcp::PostgresBus
      payloads = Queue.new
      RecordingStudioMcp::Notifier.define_singleton_method(:deliver_local) do |**kwargs|
        payloads << kwargs
      end

      ActiveRecord::Base.connection.select_value("SELECT 1")
      bus.start!
      abort "PROBE not listening" unless bus.listening?

      pid = fork { exit }
      Process.wait(pid)

      bus.publish(event_name: "recording updated", recording_id: 9)
      delivered = payloads.pop(timeout: 5)
      abort "PROBE no delivery after fork" if delivered.nil?

      puts "PROBE delivered=\#{delivered[:event_name]} id=\#{delivered[:recording_id]} listening=\#{bus.listening?}"
      bus.stop!
    RUBY

    stdout, status = run_dummy("ruby", script)
    skip "fork is not available on this platform" if stdout.include?("PROBE skip=fork")

    assert status.success?, stdout
    match = stdout.match(/PROBE delivered=(.+) id=(.+) listening=(true|false)/)
    assert match, "expected PROBE delivered line in:\n#{stdout}"
    assert_equal "recording updated", match[1]
    assert_equal "9", match[2]
    assert_equal "true", match[3], "parent should still be listening:\n#{stdout}"
  ensure
    FileUtils.rm_f(script) if defined?(script) && script
  end

  def test_server_like_boot_starts_postgres_bus
    script = File.join(DUMMY_ROOT, "tmp/postgres_bus_server_probe.rb")
    FileUtils.mkdir_p(File.dirname(script))
    File.write(script, <<~RUBY)
      # frozen_string_literal: true

      ENV["RAILS_ENV"] ||= "test"
      require "rails"
      # Same constant `rails server` defines before boot (railties ServerCommand).
      Rails.const_set(:Server, Class.new) unless Rails.const_defined?(:Server)
      require_relative "../config/environment"

      ActiveRecord::Base.connection.select_value("SELECT 1")
      bus = RecordingStudioMcp::PostgresBus
      before = ActiveRecord::Base.connection_pool.stat
      bus.start!
      after = ActiveRecord::Base.connection_pool.stat
      puts "PROBE allowed=\#{bus.start_allowed?} listening=\#{bus.listening?} enabled=\#{bus.enabled?}"
      puts "POOL_BEFORE connections=\#{before[:connections]} busy=\#{before[:busy]} idle=\#{before[:idle]} size=\#{before[:size]}"
      puts "POOL_AFTER connections=\#{after[:connections]} busy=\#{after[:busy]} idle=\#{after[:idle]} size=\#{after[:size]}"
      puts "SERVER=\#{Rails.const_defined?(:Server)}"
      puts "RUNNER=\#{defined?(Rails::Command::RunnerCommand).inspect}"
      bus.stop!
    RUBY

    stdout, status = run_dummy("ruby", script)

    assert status.success?, stdout
    assert_includes stdout, "SERVER=true"
    assert_includes stdout, "RUNNER=nil"
    assert_probe stdout, allowed: true, listening: true, enabled: true
    before = stdout.match(/POOL_BEFORE connections=(\d+) busy=(\d+) idle=(\d+) size=(\d+)/)
    after = stdout.match(/POOL_AFTER connections=(\d+) busy=(\d+) idle=(\d+) size=(\d+)/)
    assert before, "expected POOL_BEFORE in:\n#{stdout}"
    assert after, "expected POOL_AFTER in:\n#{stdout}"
    assert_equal before[1], after[1], "request pool connections changed:\n#{stdout}"
    assert_equal before[2], after[2], "request pool busy changed:\n#{stdout}"
    assert_equal before[3], after[3], "request pool idle changed:\n#{stdout}"
    assert_equal before[4], after[4], "request pool size changed:\n#{stdout}"
  ensure
    FileUtils.rm_f(script) if defined?(script) && script
  end

  def test_server_like_boot_skips_postgres_bus_when_events_are_off
    script = File.join(DUMMY_ROOT, "tmp/postgres_bus_events_off_probe.rb")
    FileUtils.mkdir_p(File.dirname(script))
    File.write(script, <<~RUBY)
      # frozen_string_literal: true

      ENV["RAILS_ENV"] ||= "test"
      require "rails"
      Rails.const_set(:Server, Class.new) unless Rails.const_defined?(:Server)
      require_relative "../config/environment"

      RecordingStudioMcp::PostgresBus.stop!
      RecordingStudioMcp.configuration.events_enabled = false
      ActiveRecord::Base.connection.select_value("SELECT 1")
      RecordingStudioMcp::PostgresBus.start!
      bus = RecordingStudioMcp::PostgresBus
      puts "PROBE allowed=\#{bus.start_allowed?} listening=\#{bus.listening?} enabled=\#{bus.enabled?}"
      bus.stop!
    RUBY

    stdout, status = run_dummy("ruby", script)

    assert status.success?, stdout
    assert_probe stdout, allowed: false, listening: false, enabled: true
  ensure
    FileUtils.rm_f(script) if defined?(script) && script
  end

  private

  def run_dummy(*command, stdin_data: nil)
    env = {
      "BUNDLE_GEMFILE" => File.join(DUMMY_ROOT, "Gemfile"),
      "RAILS_ENV" => "test",
      "DATABASE_URL" => database_url,
      "BOOTSNAP_CACHE_DIR" => File.join(DUMMY_ROOT, "tmp/cache")
    }

    Bundler.with_unbundled_env do
      cleaned = ENV.to_h.merge(env)
      cleaned.delete(RecordingStudioMcp::PostgresBus::START_ENV)
      Open3.capture2e(cleaned, "bundle", "exec", *command, chdir: DUMMY_ROOT, stdin_data: stdin_data)
    end
  end

  def database_url
    ENV.fetch(
      "DATABASE_URL",
      "postgres://postgres:postgres@localhost:5432/recording_studio_mcp_test"
    )
  end

  def assert_probe(stdout, allowed:, listening:, enabled:)
    match = stdout.match(PROBE_LINE)
    assert match, "expected PROBE line in:\n#{stdout}"
    assert_equal allowed.to_s, match[1], "allowed mismatch in:\n#{stdout}"
    assert_equal listening.to_s, match[2], "listening mismatch in:\n#{stdout}"
    assert_equal enabled.to_s, match[3], "enabled mismatch in:\n#{stdout}"
  end
end
