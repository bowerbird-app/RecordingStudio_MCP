# frozen_string_literal: true

module RecordingStudioMcp
  module InboxObserver
    class << self
      def install!
        return unless defined?(RecordingStudioNotifications)
        return unless defined?(RecordingStudio)

        hooks = RecordingStudio.configuration.hooks
        return if @installed.equal?(hooks)

        hooks.after_service(self)
        @installed = hooks
      end

      def call(service_class, notification)
        return unless notify_or_fan_out?(service_class)
        return unless inbox_row?(notification)
        return unless notification.respond_to?(:recipient)

        AfterCommit.run do
          RecordingStudioMcp.notify_inbox_changed(actor: notification.recipient)
        end
      end

      private

      def notify_or_fan_out?(service_class)
        return false unless defined?(RecordingStudioNotifications)
        return true if notify_service?(service_class)
        return true if fan_out_service?(service_class)

        false
      end

      def notify_service?(service_class)
        return false unless defined?(RecordingStudioNotifications::Services::Notify)

        service_class == RecordingStudioNotifications::Services::Notify
      end

      def fan_out_service?(service_class)
        return false unless defined?(RecordingStudioNotifications::Services::FanOut)

        service_class == RecordingStudioNotifications::Services::FanOut
      end

      def inbox_row?(notification)
        return false if notification.nil?
        return false unless notification.respond_to?(:inbox)

        notification.inbox == true
      end
    end
  end
end
