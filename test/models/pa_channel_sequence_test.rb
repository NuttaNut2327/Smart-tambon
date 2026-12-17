require "test_helper"

class PaChannelSequenceTest < ActiveSupport::TestCase
  teardown do
    PaChannelSequence.where(:id.in => %w[990102 990103]).delete_all
  end

  test "simultaneous requests receive distinct consecutive topics for the same subdistrict" do
    threads = Array.new(6) { Thread.new { PaChannelSequence.next_topic("990102") } }

    assert_equal (1..6).map { |number| "smarttambon/990102/#{number}" }, threads.map(&:value).sort
    assert_equal "smarttambon/990102/7", PaChannelSequence.next_topic("990102")
    assert_equal "smarttambon/990103/1", PaChannelSequence.next_topic("990103")
  end
end
