# frozen_string_literal: true

class RemoveServiceDeskPaidNamespaceProbationDaysFromRateLimits < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main_cell_setting
  milestone '19.7'

  def up
    execute(<<~SQL)
      UPDATE application_settings
      SET rate_limits = rate_limits - 'service_desk_paid_namespace_probation_days'
      WHERE rate_limits ? 'service_desk_paid_namespace_probation_days'
    SQL
  end

  def down
    # The setting is gone, so a removed value cannot be restored or read.
  end
end
