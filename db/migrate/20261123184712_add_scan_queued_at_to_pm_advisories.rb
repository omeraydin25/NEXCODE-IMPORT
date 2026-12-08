# frozen_string_literal: true

class AddScanQueuedAtToPmAdvisories < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :pm_advisories, :scan_queued_at, :datetime_with_timezone
  end
end
