# frozen_string_literal: true

module RecordingStudioMcp
  module EventDeliverySwitch
    module_function

    def enabled?
      EventDeliverySetting.deliveries_enabled?
    end

    def disable!
      EventDeliverySetting.disable!
    end

    def enable!
      EventDeliverySetting.enable!
    end
  end
end
