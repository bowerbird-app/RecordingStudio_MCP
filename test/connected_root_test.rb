# frozen_string_literal: true

require "test_helper"

class ConnectedRootTest < Minitest::Test
  Grant = Struct.new(:scope_recording, :root_recording)
  Recording = Struct.new(:id, :recordable_type, :root_recording_id, :root_recording)

  def test_recording_prefers_scope_recording
    scope = Recording.new("scope-1", "Workspace", "scope-1", nil)
    root = Recording.new("root-1", "Workspace", "root-1", nil)
    grant = Grant.new(scope, root)

    assert_equal scope, RecordingStudioMcp::ConnectedRoot.recording(grant)
  end

  def test_optional_id_only_for_connected_root_grant_and_revoke
    workspace = Recording.new("ws-1", "Workspace", "ws-1", nil)
    grant = Grant.new(nil, workspace)

    assert RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :grant_access)
    assert RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :revoke_access)
    refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Workspace", :list_access)
    refute RecordingStudioMcp::ConnectedRoot.optional_id?(grant, "Folder", :grant_access)
  end

  def test_descendant_matches_root_id_and_rejects_outsiders
    workspace = Recording.new("ws-1", "Workspace", "ws-1", nil)
    child = Recording.new("page-1", "Page", "ws-1", workspace)
    outsider = Recording.new("page-2", "Page", "other", nil)

    assert RecordingStudioMcp::ConnectedRoot.descendant?(workspace, workspace)
    assert RecordingStudioMcp::ConnectedRoot.descendant?(child, workspace)
    refute RecordingStudioMcp::ConnectedRoot.descendant?(outsider, workspace)
  end
end
