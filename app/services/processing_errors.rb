module ProcessingErrors
  class Base < StandardError; end

  # Transient business failure. Retry with backoff until max attempts.
  class Retryable < Base; end

  # Known unrecoverable business failure. Dead-letter immediately.
  class Permanent < Base; end

  # The operation may have succeeded, but this process cannot tell.
  # Do not retry automatically.
  class Ambiguous < Base; end

  # A processing lease expired. The original worker is assumed dead.
  class StaleLease < Retryable; end
end
