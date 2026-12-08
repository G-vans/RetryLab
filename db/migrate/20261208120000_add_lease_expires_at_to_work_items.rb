class AddLeaseExpiresAtToWorkItems < ActiveRecord::Migration[8.1]
  def change
    add_column :work_items, :lease_expires_at, :datetime
    add_index :work_items, [:status, :lease_expires_at]
  end
end
