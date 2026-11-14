class RetryPolicy

  BASE_DELAY = 5
  MAX_DELAY = 60

  def self.delay_for(attempt_number)
    exponent = [attempt_number - 1, 0].max

    seconds = BASE_DELAY * (2**exponent)

    [seconds, MAX_DELAY].min.seconds
  end
end