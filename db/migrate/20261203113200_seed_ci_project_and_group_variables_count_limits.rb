# frozen_string_literal: true

class SeedCiProjectAndGroupVariablesCountLimits < Gitlab::Database::Migration[2.4]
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
    premium_trial
    ultimate_trial_paid_customer
    opensource
  ].freeze

  LIMITS = {
    'ci_project_variables_count' => 1000,
    'ci_group_variables_count' => 1000
  }.freeze

  def up
    return unless Gitlab.com_except_jh?

    PLANS.each do |plan|
      LIMITS.each { |limit_name, value| create_or_update_plan_limit(limit_name, plan, value) }
    end
  end

  def down
    return unless Gitlab.com_except_jh?

    PLANS.each do |plan|
      LIMITS.each_key { |limit_name| create_or_update_plan_limit(limit_name, plan, 0) }
    end
  end
end
