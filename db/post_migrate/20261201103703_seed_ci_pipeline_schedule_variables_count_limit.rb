# frozen_string_literal: true

class SeedCiPipelineScheduleVariablesCountLimit < Gitlab::Database::Migration[2.4]
  restrict_gitlab_migration gitlab_schema: :gitlab_main

  milestone '19.7'

  # On GitLab.com the helper also upserts the plans row, so each call locks two tables.
  disable_ddl_transaction!

  PLANS = %w[
    free
    bronze
    silver
    premium
    gold
    ultimate
    ultimate_trial
    ultimate_trial_paid_customer
    premium_trial
    opensource
  ].freeze

  LIMIT = 1200

  def up
    return unless Gitlab.com_except_jh?

    PLANS.each do |plan|
      create_or_update_plan_limit('ci_pipeline_schedule_variables_count', plan, LIMIT)
    end
  end

  # @note Restores 0, the value on every GitLab.com plan before this migration.
  def down
    return unless Gitlab.com_except_jh?

    PLANS.each do |plan|
      create_or_update_plan_limit('ci_pipeline_schedule_variables_count', plan, 0)
    end
  end
end
