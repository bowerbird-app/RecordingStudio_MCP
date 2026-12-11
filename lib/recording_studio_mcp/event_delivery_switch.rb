# frozen_string_literal: true

module RecordingStudioMcp
  module EventDeliverySwitch
    module_function

    def enabled?
      setting = setting_class
      return true if setting.nil?

      setting.deliveries_enabled?
    end

    def disable!
      setting_class&.disable!
    end

    def enable!
      setting_class&.enable!
    end

    def setting_class
      RecordingStudioMcp.const_get(:EventDeliverySetting)
    rescue NameError
      nil
    end
    private_class_method :setting_class
  end
end
