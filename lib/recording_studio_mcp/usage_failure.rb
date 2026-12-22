# frozen_string_literal: true

module RecordingStudioMcp
  class UsageFailure < ActiveSupport::CurrentAttributes
    attribute :error_class, :error_message

    def self.capture(error)
      self.error_class = error.class.name
      self.error_message = error.message.to_s
    end
  end
end
