# frozen_string_literal: true

module RecordingStudioMcp
  class Dispatcher
    private

    def load_recording(recordable_type, id, include_trashed: false, action_name: nil)
      raise RecordingStudioApi::InvalidActionInputError, "id is required" if id.blank?

      recording = scoped_recordings(include_trashed).find_by(id: id)
      raise RecordingStudioApi::NotFoundError, "Resource was not found in this API scope" if recording.nil?

      unless recording.recordable_type == recordable_type
        raise RecordingStudioApi::NotFoundError, type_mismatch_message(recording, recordable_type, action_name)
      end

      recording
    end

    def load_capability_target(recordable_type, args, action)
      unless public_published_capability?(action)
        return [load_recording(recordable_type, args["id"], action_name: action.name), false]
      end

      resolve_public_published_target(recordable_type, args["id"])
    end

    def resolve_public_published_target(recordable_type, id)
      raise RecordingStudioApi::InvalidActionInputError, "id is required" if id.blank?

      result = handler_scope { public_published_resolve!(recordable_type, id) }
      raise RecordingStudioApi::NotFoundError, HANDLER_SCOPE_MISS if result.nil?

      [result.recording, result.public_target?]
    end

    def public_published_resolve!(recordable_type, id)
      RecordingStudioApi::HandlerGuard.resolve_target!(
        access_grant: access_grant,
        id: id,
        recordable_type: recordable_type,
        target: :public_published
      )
    end

    def public_published_capability?(action)
      action.respond_to?(:public_published_target?) && action.public_published_target?
    end

    def type_mismatch_message(recording, recordable_type, action_name = nil)
      expected = catalog.displayed_type_name(recordable_type)
      found = recording.recordable_type.to_s
      return "Resource was not found in this API scope" unless catalog.type_names.include?(found)

      actual = catalog.displayed_type_name(found)
      "Resource type does not match #{expected}. This id is a #{actual}. " \
        "Use that item's #{type_mismatch_id_word(recordable_type, action_name)}."
    end

    def type_mismatch_id_word(recordable_type, action_name)
      return "root_id" if named_connected_root_access_tool?(recordable_type, action_name)

      "content_id"
    end

    # Same named-tool gate as apply_connected_root_access_id!: generic
    # capability_action stays content_id even when optional_id? is true.
    def named_connected_root_access_tool?(recordable_type, action_name)
      named_tool_call? && ConnectedRoot.optional_id?(access_grant, recordable_type, action_name)
    end

    def named_tool_call?
      @tool_name.present? && !surface.tree_tool?(@tool_name)
    end

    def scoped_recordings(include_trashed)
      return access_grant.accessible_recordings(include_trashed: true) if include_trashed

      access_grant.accessible_recordings
    end

    def serialize_capability_result(action, result, args = {})
      return result.fetch(:json) if result.is_a?(Hash) && result.key?(:json)

      serializer = action.serializer || RecordingStudioApi::Serializers::ResourceRecordingSerializer
      return recording_serializer_call(serializer, result, args) if default_recording_serializer?(serializer)

      serializer.call(result)
    end

    def recording_serializer_call(serializer, result, args)
      serializer.call(
        result,
        version: api_version,
        api: api_key,
        context: recording_context_for(result, args)
      )
    end

    def recording_context_for(result, args)
      RecordingStudioApi::RelationshipContext.for(
        recordings: recording_result?(result) ? [result] : [],
        include_values: args["include"],
        scoped_recordings: access_grant.accessible_recordings,
        api_key: api_key,
        api_version: api_version,
        access_grant: access_grant,
        params: args
      )
    end

    def recording_result?(result)
      result.respond_to?(:recordable_type) && result.respond_to?(:recordable)
    end

    def default_recording_serializer?(serializer)
      serializer == RecordingStudioApi::Serializers::ResourceRecordingSerializer
    end
  end
end
