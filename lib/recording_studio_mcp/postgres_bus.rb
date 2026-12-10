# frozen_string_literal: true

require "json"

module RecordingStudioMcp
  # Cross-process MCP subscription fan-out via Postgres LISTEN/NOTIFY.
  #
  # The listen thread starts only when config.events_enabled is on, and
  # only in long-lived server or worker processes. Rake tasks, rails console,
  # and rails runner skip it unless RECORDING_STUDIO_MCP_POSTGRES_BUS=1 is set.
  # Set that same variable to 0 to force the bus off. LISTEN uses a dedicated
  # Postgres connection from the same database config, not a request-pool slot.
  # Forked workers (Puma preload) drop an inherited listen socket without
  # finishing it, so the parent's backend stays open.
  module PostgresBus
    CHANNEL = "recording_studio_mcp_events"
    START_ENV = "RECORDING_STUDIO_MCP_POSTGRES_BUS"
    STOP_JOIN_TIMEOUT = 5
    WAIT_TIMEOUT_SECONDS = 1
    RECONNECT_BASE_SECONDS = 0.5
    RECONNECT_MAX_SECONDS = 5
    WARN_INTERVAL_SECONDS = 5
    START_ON = %w[1 true yes].freeze
    START_OFF = %w[0 false no].freeze

    module_function

    def enabled?
      return false unless defined?(ActiveRecord::Base)
      return false unless ActiveRecord::Base.connected?

      ActiveRecord::Base.connection.adapter_name.match?(/postg/i)
    rescue StandardError
      false
    end

    # Whether this process should open a LISTEN thread on boot.
    # Public Rails signals only: Console, Rake top-level tasks,
    # Rails::Command::RunnerCommand (loaded before boot_application! for
    # `rails runner` — ARGV no longer contains "runner" by then), plus START_ENV.
    def start_allowed?
      override = env_start_override
      return override unless override.nil?
      return false unless needed?

      !(rails_console? || rake_task? || rails_runner?)
    end

    # True when config.events_enabled is on. The env flag still overrides start.
    def needed?
      events_wanted?
    end

    def publish(event_name:, recording_id: nil, actor: nil)
      payload = JSON.generate(notify_payload(event_name: event_name, recording_id: recording_id, actor: actor))
      quoted = ActiveRecord::Base.connection.quote(payload)
      ActiveRecord::Base.connection.execute("NOTIFY #{CHANNEL}, #{quoted}")
    end

    def listening?
      mutex.synchronize { @listen_ready == true && @thread&.alive? == true }
    end

    def start!
      return unless enabled?
      return unless start_allowed?

      drop_inherited_listen_connection

      already_running = false
      spawned = false
      mutex.synchronize do
        if @thread&.alive?
          already_running = true
        else
          @owner_pid = Process.pid
          register_shutdown_hook!
          @running = true
          @listen_ready = false
          @thread = Thread.new { listen_loop }
          spawned = true
        end
      end
      wait_until_listen_ready if spawned || already_running
    end

    # Signal the LISTEN loop to exit, wake it, join the thread, then release the
    # dedicated connection. Safe to call more than once. If the join times out,
    # the connection is left alone — the thread may still be using it.
    def stop!
      thread = nil
      mutex.synchronize do
        @running = false
        @listen_ready = false
        thread = @thread
        @thread = nil
        @last_warn_at = nil
      end

      wake_listen_loop
      return if thread.nil?

      finished = thread.join(STOP_JOIN_TIMEOUT)
      if finished.nil? && thread.alive?
        log_warn("listen thread did not stop within #{STOP_JOIN_TIMEOUT}s; " \
                 "leaving connection for process exit")
        return
      end

      release_listen_connection
    end

    def handle_payload(payload)
      data = JSON.parse(payload.to_s)
      event_name = data["event"]
      return if event_name.blank?

      if Inbox.event?(event_name)
        actor = load_actor(data["actor_type"], data["actor_id"])
        return if actor.nil?

        Notifier.deliver_local(event_name: event_name, actor: actor)
      else
        recording_id = data["id"]
        return if recording_id.blank?

        Notifier.deliver_local(event_name: event_name, recording_id: recording_id)
      end
    rescue StandardError
      nil
    end

    def mutex
      @mutex ||= Mutex.new
    end
    private_class_method :mutex

    def notify_payload(event_name:, recording_id:, actor:)
      data = { "event" => event_name.to_s }
      data["id"] = recording_id.to_s if recording_id.present?
      if actor.respond_to?(:id) && actor.id.present?
        data["actor_type"] = actor.class.name
        data["actor_id"] = actor.id.to_s
      end
      data
    end
    private_class_method :notify_payload

    def load_actor(type_name, id)
      return if type_name.blank? || id.blank?
      return unless defined?(type_name.constantize)

      type_name.constantize.find_by(id: id)
    rescue NameError, ArgumentError
      nil
    end
    private_class_method :load_actor

    def events_wanted?
      RecordingStudioMcp.configuration.events_enabled == true
    rescue StandardError
      false
    end
    private_class_method :events_wanted?

    def env_start_override
      flag = ENV.fetch(START_ENV, nil)&.strip&.downcase
      return true if START_ON.include?(flag)
      return false if START_OFF.include?(flag)

      nil
    end
    private_class_method :env_start_override

    def rails_console?
      defined?(Rails) && Rails.const_defined?(:Console)
    end
    private_class_method :rails_console?

    def rake_task?
      defined?(Rake) &&
        Rake.respond_to?(:application) &&
        Rake.application&.top_level_tasks&.any?
    end
    private_class_method :rake_task?

    # railties 8.1 RunnerCommand#perform calls boot_application! after the
    # command class is loaded; commands.rb has already shifted "runner" off ARGV.
    def rails_runner?
      defined?(Rails::Command::RunnerCommand)
    end
    private_class_method :rails_runner?

    def register_shutdown_hook!
      return if @shutdown_hook_registered

      @shutdown_hook_registered = true
      # at_exit runs LIFO: register after ActiveRecord so we stop before it
      # disconnects the pool on process exit. Forked children drop the
      # inherited socket without finishing it.
      at_exit { shutdown_if_owner! }
    end
    private_class_method :register_shutdown_hook!

    def shutdown_if_owner!
      if inherited_listen_connection?
        drop_inherited_listen_connection
        return
      end

      stop!
    end
    private_class_method :shutdown_if_owner!

    def inherited_listen_connection?
      @owner_pid && @owner_pid != Process.pid
    end
    private_class_method :inherited_listen_connection?

    # Drop the inherited ListenSocket without PG::Connection#finish.
    # Finishing would PQfinish the shared backend and close the parent's LISTEN.
    def drop_inherited_listen_connection
      connection = nil
      mutex.synchronize do
        return unless inherited_listen_connection?

        connection = @listen_connection
        @listen_connection = nil
        @running = false
        @listen_ready = false
        @thread = nil
        @owner_pid = nil
      end
      return unless connection.respond_to?(:abandon!)

      connection.abandon!
    end
    private_class_method :drop_inherited_listen_connection

    def listen_loop
      attempts = 0
      while running?
        begin
          raw = open_listen_socket
          # Reset attempts only after a successful wait, not merely on reconnect.
          attempts = poll_notifications(raw, attempts)
        rescue StandardError => e
          raise unless listen_recoverable_error?(e)

          handle_listen_failure(e, attempts)
          break unless running?

          attempts += 1
          break unless reconnect_after_failure?(attempts)
        end
      end
    ensure
      release_listen_connection
    end
    private_class_method :listen_loop

    def handle_listen_failure(error, attempts)
      log_warn_rate_limited(
        :listen_failure,
        "LISTEN failed (attempt #{attempts + 1}): #{error.class}: #{error.message}"
      )
      release_listen_connection
    end
    private_class_method :handle_listen_failure

    # Retry indefinitely with exponential backoff capped at RECONNECT_MAX_SECONDS
    # until stop! clears @running.
    def reconnect_after_failure?(attempts)
      delay = reconnect_delay(attempts)
      log_warn_rate_limited(
        :reconnect,
        "LISTEN reconnecting in #{delay}s (attempt #{attempts})"
      )
      interruptible_sleep(delay)
      running?
    end
    private_class_method :reconnect_after_failure?

    def reconnect_delay(attempts)
      # 0.5 * 2^3 = 4; 0.5 * 2^4 = 8 > 5s cap. Avoid huge exponents.
      return RECONNECT_MAX_SECONDS if attempts >= 5

      RECONNECT_BASE_SECONDS * (2**(attempts - 1))
    end
    private_class_method :reconnect_delay

    def interruptible_sleep(seconds)
      deadline = monotonic_now + seconds
      while running?
        remaining = deadline - monotonic_now
        break if remaining <= 0

        sleep_wait([remaining, 0.1].min)
      end
    end
    private_class_method :interruptible_sleep

    def monotonic_now
      Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
    private_class_method :monotonic_now

    def sleep_wait(seconds)
      sleep(seconds)
    end
    private_class_method :sleep_wait

    def open_listen_socket
      connection = listen_connection
      connection.execute("LISTEN #{CHANNEL}")
      mutex.synchronize { @listen_ready = true }
      connection.raw_connection
    end
    private_class_method :open_listen_socket

    # Returns the updated attempts counter. A successful wait_for_notify resets it.
    def poll_notifications(raw, attempts)
      while running?
        wait_once(raw)
        attempts = 0
      end
      attempts
    end
    private_class_method :poll_notifications

    def wait_once(raw)
      raw.wait_for_notify(WAIT_TIMEOUT_SECONDS) do |_channel, _pid, payload|
        handle_payload(payload)
      end
    end
    private_class_method :wait_once

    def running?
      mutex.synchronize { @running == true }
    end
    private_class_method :running?

    def wake_listen_loop
      return unless defined?(ActiveRecord::Base)
      return unless ActiveRecord::Base.connected?

      ActiveRecord::Base.connection.execute("NOTIFY #{CHANNEL}")
    rescue StandardError
      nil
    end
    private_class_method :wake_listen_loop

    def listen_connection
      mutex.synchronize { return @listen_connection if @listen_connection }

      connection = open_listen_connection
      extra = nil
      kept = nil
      mutex.synchronize do
        if !@running
          extra = connection
        elsif @listen_connection
          extra = connection
          kept = @listen_connection
        else
          @listen_connection = connection
          kept = connection
        end
      end
      disconnect_listen_connection(extra) if extra
      kept
    end

    # Dedicated PG socket from the same db config. Not a request-pool checkout.
    def open_listen_connection
      require "pg" unless defined?(PG)
      config = ActiveRecord::Base.connection_db_config.configuration_hash
      ListenSocket.connect(ListenSocket.params_for(config))
    end

    # Real clock, not monotonic_now: reconnect tests stub that helper.
    def wait_until_listen_ready
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + STOP_JOIN_TIMEOUT
      loop do
        return if listening?

        dead = mutex.synchronize { @thread.nil? || !@thread.alive? }
        return if dead
        return if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.01
      end
    end
    private_class_method :wait_until_listen_ready
    private_class_method :listen_connection
    private_class_method :open_listen_connection

    # Idempotent. Never exec on a dead connection: skip UNLISTEN when the
    # socket is already gone, and rescue IOError/PG::Error so rake exit cannot
    # turn a closed stream into a segfault path through the adapter.
    def release_listen_connection
      connection = nil
      mutex.synchronize do
        @listen_ready = false
        connection = @listen_connection
        @listen_connection = nil
      end
      return if connection.nil?

      unlisten_if_alive(connection)
      disconnect_listen_connection(connection)
    end
    private_class_method :release_listen_connection

    def unlisten_if_alive(connection)
      return unless connection_usable?(connection)

      connection.execute("UNLISTEN #{CHANNEL}")
    rescue StandardError
      nil
    end
    private_class_method :unlisten_if_alive

    def connection_usable?(connection)
      return false unless connection

      raw = connection.raw_connection
      return false if raw.nil? || finished_raw?(raw) || inactive_connection?(connection)

      true
    rescue StandardError
      false
    end
    private_class_method :connection_usable?

    def finished_raw?(raw)
      raw.respond_to?(:finished?) && raw.finished?
    end
    private_class_method :finished_raw?

    def inactive_connection?(connection)
      connection.respond_to?(:active?) && !connection.active?
    end
    private_class_method :inactive_connection?

    def disconnect_listen_connection(connection)
      if inherited_listen_connection?
        connection.abandon! if connection.respond_to?(:abandon!)
        return
      end

      connection.disconnect!
    rescue StandardError
      nil
    end
    private_class_method :disconnect_listen_connection

    def listen_recoverable_error?(error)
      return true if error.is_a?(IOError)
      return true if defined?(PG::Error) && error.is_a?(PG::Error)
      return true if defined?(ActiveRecord::ActiveRecordError) && error.is_a?(ActiveRecord::ActiveRecordError)

      false
    end
    private_class_method :listen_recoverable_error?

    def log_warn_rate_limited(key, message)
      now = monotonic_now
      mutex.synchronize do
        @last_warn_at ||= {}
        last = @last_warn_at[key]
        return if last && (now - last) < WARN_INTERVAL_SECONDS

        @last_warn_at[key] = now
      end
      log_warn(message)
    end
    private_class_method :log_warn_rate_limited

    def log_warn(message)
      return unless defined?(Rails) && Rails.respond_to?(:logger) && Rails.logger

      Rails.logger.warn("[RecordingStudioMcp::PostgresBus] #{message}")
    end
    private_class_method :log_warn

    # Thin PG wrapper so LISTEN/UNLISTEN stay off the Active Record request pool.
    class ListenSocket
      def self.connect(params)
        require "pg" unless defined?(PG)
        new(PG.connect(**params))
      end

      def self.params_for(config_hash)
        require "pg" unless defined?(PG)
        mapped = libpq_aliases(config_hash)
        mapped.slice(*(PG::Connection.conndefaults_hash.keys + [:requiressl]))
      end

      def self.libpq_aliases(config_hash)
        params = {}
        config_hash.to_h.compact.each { |key, value| params[key.to_sym] = value }
        params[:user] = params.delete(:username) if params[:username]
        params[:dbname] = params.delete(:database) if params[:database]
        params
      end
      private_class_method :libpq_aliases

      def initialize(raw)
        @raw = raw
      end

      def execute(sql)
        @raw.exec(sql)
      end

      def raw_connection
        @raw
      end

      def active?
        return false if @raw.nil? || finished_raw?

        @raw.status == PG::CONNECTION_OK
      rescue StandardError
        false
      end

      def disconnect!
        return if @raw.nil? || finished_raw?

        @raw.finish
      rescue StandardError
        nil
      end

      # Drop this process's copy of an inherited socket. Do not finish: PQfinish
      # would close the parent's backend. Point the fd at File::NULL first so a
      # later GC free cannot write Terminate on the shared TCP connection.
      def abandon!
        raw = @raw
        @raw = nil
        return if raw.nil? || (raw.respond_to?(:finished?) && raw.finished?)
        return unless raw.respond_to?(:socket)

        io = IO.for_fd(raw.socket, autoclose: false)
        io.reopen(File::NULL, "r+")
      rescue StandardError
        nil
      end

      private

      def finished_raw?
        @raw.respond_to?(:finished?) && @raw.finished?
      end
    end
  end
end
