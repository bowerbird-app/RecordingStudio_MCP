# frozen_string_literal: true

require "test_helper"

class ErrorTextTest < Minitest::Test
  SENTENCE = RecordingStudioMcp::ErrorText::SENTENCE

  def test_appends_the_support_ticket_sentence_once
    assert_equal "Boom #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket("Boom")
  end

  def test_keeps_a_trailing_space_and_does_not_repeat_the_sentence
    already = "Boom #{SENTENCE}"
    spaced = "Boom "

    assert_equal already, RecordingStudioMcp::ErrorText.with_support_ticket(already)
    assert_equal "Boom #{SENTENCE}", RecordingStudioMcp::ErrorText.with_support_ticket(spaced)
  end
end
