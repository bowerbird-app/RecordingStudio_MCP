# frozen_string_literal: true

require "test_helper"

class InboxObserverTest < Minitest::Test
  StoredNotification = Struct.new(:inbox, :recipient, keyword_init: true)
  OtherService = Class.new

  def test_install_skips_when_notifications_is_absent
    hide_notifications do
      RecordingStudio.configuration.hooks.clear(:after_service)
      RecordingStudioMcp::InboxObserver.instance_variable_set(:@installed, nil)
      RecordingStudioMcp::InboxObserver.install!

      refute RecordingStudio.configuration.hooks.registered?(:after_service)
    end
  end

  def test_newly_stored_inbox_row_from_notify_signals_recipient
    with_notification_services do
      actor = Object.new
      stored = StoredNotification.new(inbox: true, recipient: actor)

      assert_equal [actor], signalled_for(RecordingStudioNotifications::Services::Notify, stored)
    end
  end

  def test_newly_stored_inbox_row_from_fan_out_signals_recipient
    with_notification_services do
      actor = Object.new
      stored = StoredNotification.new(inbox: true, recipient: actor)

      assert_equal [actor], signalled_for(RecordingStudioNotifications::Services::FanOut, stored)
    end
  end

  def test_skips_a_stored_notification_that_is_not_an_inbox_item
    with_notification_services do
      stored = StoredNotification.new(inbox: false, recipient: Object.new)

      assert_empty signalled_for(RecordingStudioNotifications::Services::Notify, stored)
    end
  end

  def test_skips_other_service_classes
    with_notification_services do
      stored = StoredNotification.new(inbox: true, recipient: Object.new)

      assert_empty signalled_for(OtherService, stored)
    end
  end

  def test_install_is_idempotent_when_notifications_is_present
    with_notification_services do
      RecordingStudio.configuration.hooks.clear(:after_service)
      RecordingStudioMcp::InboxObserver.instance_variable_set(:@installed, nil)
      RecordingStudioMcp::InboxObserver.install!
      RecordingStudioMcp::InboxObserver.install!

      actor = Object.new
      stored = StoredNotification.new(inbox: true, recipient: actor)
      signalled = []
      RecordingStudioMcp.stub(:notify_inbox_changed, ->(actor:) { signalled << actor }) do
        RecordingStudio.configuration.hooks.run(
          :after_service,
          RecordingStudioNotifications::Services::Notify,
          stored
        )
      end

      assert_equal [actor], signalled
    end
  end

  private

  def signalled_for(service_class, stored)
    signalled = []
    RecordingStudioMcp.stub(:notify_inbox_changed, ->(actor:) { signalled << actor }) do
      RecordingStudioMcp::InboxObserver.call(service_class, stored)
    end
    signalled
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

  def with_notification_services
    created = []
    unless defined?(RecordingStudioNotifications)
      Object.const_set(:RecordingStudioNotifications, Module.new)
      created << [:root]
    end
    unless RecordingStudioNotifications.const_defined?(:Services, false)
      RecordingStudioNotifications.const_set(:Services, Module.new)
      created << [:services]
    end
    services = RecordingStudioNotifications::Services
    unless services.const_defined?(:Notify, false)
      services.const_set(:Notify, Class.new)
      created << [:notify]
    end
    unless services.const_defined?(:FanOut, false)
      services.const_set(:FanOut, Class.new)
      created << [:fan_out]
    end
    yield
  ensure
    services = RecordingStudioNotifications::Services if defined?(RecordingStudioNotifications)
    services.send(:remove_const, :FanOut) if created.include?([:fan_out]) && services&.const_defined?(:FanOut, false)
    services.send(:remove_const, :Notify) if created.include?([:notify]) && services&.const_defined?(:Notify, false)
    if created.include?([:services]) && defined?(RecordingStudioNotifications) &&
       RecordingStudioNotifications.const_defined?(:Services, false)
      RecordingStudioNotifications.send(:remove_const, :Services)
    end
    if created.include?([:root]) && defined?(RecordingStudioNotifications)
      Object.send(:remove_const, :RecordingStudioNotifications)
    end
  end
end
