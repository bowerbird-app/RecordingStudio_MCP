# frozen_string_literal: true

module RecordingStudioMcp
  # Named grant/revoke id default for a connection whose grant sits on a root.
  # Authorization stays on Accessible.
  module ConnectedRoot
    ACCESS_ACTIONS = %w[grant_access revoke_access].freeze

    module_function

    def recording(grant)
      Inbox.recording_for(grant)
    end

    def type_name(grant)
      workspace = recording(grant)
      return if workspace.nil? || !workspace.respond_to?(:recordable_type)

      workspace.recordable_type.to_s
    end

    def access_action?(action_name)
      ACCESS_ACTIONS.include?(action_name.to_s)
    end

    def optional_id?(grant, type_name, action_name)
      return false unless access_action?(action_name)

      workspace = recording(grant)
      return false unless workspace
      return false unless RecordingStudio.root_recording?(workspace)

      type_name.to_s == workspace.recordable_type.to_s
    end
  end
end
