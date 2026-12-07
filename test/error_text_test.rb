# frozen_string_literal: true

require "test_helper"

class ErrorTextTest < Minitest::Test
  SENTENCE = RecordingStudioMcp::ErrorText::SENTENCE
  Registration = Struct.new(:name, :title, :description, :output, keyword_init: true)

  def test_appends_the_support_ticket_sentence_once
    assert_equal "Boom. #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("Boom")
  end

  def test_adds_a_period_when_the_message_has_no_ending_punctuation
    assert_equal "id is required. #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("id is required")
  end

  def test_keeps_existing_ending_punctuation
    assert_equal "Boom. #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("Boom.")
    assert_equal "Boom! #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("Boom!")
    assert_equal "Boom? #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("Boom?")
  end

  def test_keeps_a_trailing_space_and_does_not_repeat_the_sentence
    already = "Boom. #{SENTENCE}"
    spaced = "Boom "

    assert_equal already, RecordingStudioMcp::ErrorText.with_support_ticket(already)
    assert_equal "Boom. #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket(spaced)
  end

  def test_identifies_support_ticket_tools_from_name_only
    copy = Registration.new(
      name: "file_issue",
      title: "File a support ticket",
      description: "If this fails, open a support ticket.",
      output: "the support ticket"
    )

    assert RecordingStudioMcp::ErrorText.support_ticket_tool?("open_support_ticket")
    assert RecordingStudioMcp::ErrorText.support_ticket_tool?("list_support_tickets")
    assert RecordingStudioMcp::ErrorText.support_ticket_tool?(
      "show_page",
      Registration.new(name: "open_support_ticket", title: "Show", description: "Show.", output: "ok")
    )
    refute RecordingStudioMcp::ErrorText.support_ticket_tool?("file_issue", copy)
    refute RecordingStudioMcp::ErrorText.support_ticket_tool?("show")
  end
end
