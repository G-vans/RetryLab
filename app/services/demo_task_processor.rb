class DemoTaskProcessor
  class SimulatedFailure < ProcessingErrors::Retryable; end

  def self.call(work_item)
    case work_item.failure_mode
    when "succeed"
      true
    when "fail_once"
      if work_item.attempts_count == 1
        raise SimulatedFailure, "Simulated temporary failure"
      end

      true
    when "always_fail"
      raise SimulatedFailure, "Simulated permanent failure"
    when "permanent"
      raise ProcessingErrors::Permanent, "Simulated non-retryable failure"
    when "ambiguous"
      raise ProcessingErrors::Ambiguous, "Simulated ambiguous outcome"
    else
      raise ArgumentError, "Unsupported failure mode"
    end
  end
end
