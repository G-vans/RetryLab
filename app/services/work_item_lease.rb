class WorkItemLease
  DURATION = 30.seconds

  def self.expires_at(from: Time.current)
    from + DURATION
  end

  def self.heartbeat!(work_item)
    work_item.update!(lease_expires_at: expires_at)
  end

  def self.expired?(work_item, at: Time.current)
    work_item.processing? &&
      (work_item.lease_expires_at.nil? || work_item.lease_expires_at <= at)
  end
end
