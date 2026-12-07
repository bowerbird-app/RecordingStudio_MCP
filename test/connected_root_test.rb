# frozen_string_literal: true

require "test_helper"

class ConnectedRootTest < Minitest::Test
  Grant = Struct.new(:scope_recording, :root_recording, :access_recording)
  Recording = Struct.new(:id, :recordable_type, :root_recording_id)

  def test_recording_prefers_root_recording
    scope = Recording.new("scope-1", "Folder", "root-1")
    root = Recording.new("root-1", "Workspace", "root-1")
    grant = Grant.new(scope, root, nil)

    assert_equal root, RecordingStudioMcp::ConnectedRoot.recording(grant)
  end

  def test_recording_falls_back_to_access_recording
    access = Recording.new("access-1", "Workspace", "access-1")
    grant = Grant.new(nil, nil, access)

    assert_equal access, RecordingStudioMcp::ConnectedRoot.recording(grant)
  end

  def test_optional_id_only_for_named_root_grant_and_revoke
    workspace = Recording.new("ws-1", "Workspace", "ws-1")
    grant = Grant.new(nil, workspace, nil)

    RecordingStudio.stub(:root_recording?, true) do
      assert RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :grant_access)
      assert RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :revoke_access)
      refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :list_access)
      refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :update_access)
      refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Folder", :grant_access)
    end
  end

  def test_optional_id_false_when_the_grant_is_not_on_a_root
    folder = Recording.new("folder-1", "Folder", "ws-1")
    grant = Grant.new(nil, folder, nil)

    RecordingStudio.stub(:root_recording?, false) do
      refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Folder", :grant_access)
      refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Folder", :revoke_access)
    end
  end
end
