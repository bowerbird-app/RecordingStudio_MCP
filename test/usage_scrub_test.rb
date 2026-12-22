# frozen_string_literal: true

require "test_helper"

class UsageScrubTest < Minitest::Test
  def test_scrubs_tokens_secrets_emails_and_argument_values
    text = "failed Secret title for ada@example.com Bearer rsoauth_at_livevalue " \
           "client_secret=abcd https://user:pass@example.test/hook"
    cleaned = RecordingStudioMcp::UsageScrub.message(text, arguments: { "title" => "Secret title" })

    refute_includes cleaned, "Secret title"
    refute_includes cleaned, "ada@example.com"
    refute_includes cleaned, "rsoauth_at_livevalue"
    refute_includes cleaned, "client_secret=abcd"
    refute_includes cleaned, "user:pass"
    assert_includes cleaned, "[filtered]"
  end

  def test_truncates_long_messages
    cleaned = RecordingStudioMcp::UsageScrub.message("x" * 400)

    assert_equal 255, cleaned.length
  end
end
