module WorkItems
  class Submit
    Result = Struct.new(:work_item, :duplicate, :persisted, keyword_init: true)

    def initialize(attrs)
      @attrs = attrs.to_h.with_indifferent_access
    end

    def call
      key = @attrs[:idempotency_key].presence

      if key.present?
        existing = WorkItem.find_by(idempotency_key: key)
        return Result.new(work_item: existing, duplicate: true, persisted: true) if existing
      end

      work_item = WorkItem.new(@attrs)

      ApplicationRecord.transaction do
        work_item.save!
        OutboxEnqueue.process_work_item(work_item.id)
      end

      Result.new(work_item: work_item, duplicate: false, persisted: true)
    rescue ActiveRecord::RecordInvalid
      Result.new(work_item: work_item, duplicate: false, persisted: false)
    rescue ActiveRecord::RecordNotUnique
      existing = WorkItem.find_by!(idempotency_key: key)
      Result.new(work_item: existing, duplicate: true, persisted: true)
    end
  end
end
