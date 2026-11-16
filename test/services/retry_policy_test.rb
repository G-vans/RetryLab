require "test_helper"

class RetryPolicyTest < ActiveSupport::TestCase
  test "first retry waits five seconds" do
    assert_equal 5.seconds, RetryPolicy.delay_for(1)
  end

  test "second retry waits ten seconds" do
    assert_equal 10.seconds, RetryPolicy.delay_for(2)
  end

  test "third retry waits twenty seconds" do
    assert_equal 20.seconds, RetryPolicy.delay_for(3)
  end

  test "delay is capped at sixty seconds" do
    assert_equal 60.seconds, RetryPolicy.delay_for(10)
  end
end