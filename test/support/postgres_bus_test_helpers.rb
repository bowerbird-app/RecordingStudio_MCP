# frozen_string_literal: true

module PostgresBusTestHelpers
  def wait_until(timeout: 2, message: "condition")
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        raise "timed out after #{timeout}s waiting for #{message}"
      end

      sleep 0.01
    end
  end

  def wait_until_listening(timeout: 2)
    wait_until(timeout: timeout, message: "PostgresBus.listening?") do
      RecordingStudioMcp::PostgresBus.listening?
    end
  end

  def gated_listen_connection(raw, listen_started, allow_listen)
    listen_connection = Object.new
    listen_connection.define_singleton_method(:execute) do |sql|
      next unless sql.to_s.start_with?("LISTEN")

      listen_started << true
      allow_listen.pop
    end
    listen_connection.define_singleton_method(:raw_connection) { raw }
    listen_connection.define_singleton_method(:active?) { true }
    listen_connection
  end

  def stub_pool(listen_connection)
    pool = Object.new
    pool.define_singleton_method(:checkout) { listen_connection }
    pool.define_singleton_method(:checkin) { |_| }
    pool
  end

  def idle_raw_connection
    raw = Object.new
    raw.define_singleton_method(:wait_for_notify) { |*_args| sleep 0.05 }
    raw
  end
end
