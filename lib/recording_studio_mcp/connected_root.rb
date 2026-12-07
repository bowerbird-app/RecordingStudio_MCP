# frozen_string_literal: true

module RecordingStudioMcp
  # Connection workspace for grant/revoke id defaults. Authorization stays on Accessible.
  module ConnectedRoot
    ACCESS_ACTIONS = %w[grant_access revoke_access].freeze

    module_function

    def recording(grant)
      return if grant.nil?
      return grant.scope_recording if grant.respond_to?(:scope_recording) && grant.scope_recording
      return grant.root_recording if grant.respond_to?(:root_recording)

      nil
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
      access_action?(action_name) && type_name.to_s == type_name(grant)
    end

    def descendant?(recording, workspace)
      wid = id_of(workspace)
      return false if recording.nil? || wid.blank?
      return true if id_of(recording) == wid || id_of(recording, :root_recording_id) == wid
      return false unless recording.respond_to?(:root_recording)

      id_of(recording.root_recording) == wid
    end

    def id_of(record, method = :id)
      return unless record.respond_to?(method)

      record.public_send(method).to_s.presence
    end
  end
end
