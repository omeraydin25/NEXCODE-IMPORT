# frozen_string_literal: true

# Seeds enforcement history so the table is populated for local development and upgrade testing:
# a closed enforcing period followed by the open monitoring period, matching the default setting (off).
Gitlab::Seeder.quiet do
  model = Security::DependencyFirewallEnforcementPeriod

  Group.top_level.limit(5).each do |group|
    next if model.any_for_namespace?(group.id)

    turned_off_at = 3.days.ago
    changed_by_id = group.first_owner&.id

    model.transaction do
      model.create!(namespace_id: group.id, state: :enforcing, started_at: 10.days.ago, ended_at: turned_off_at,
        changed_by_id: changed_by_id)
      model.create!(namespace_id: group.id, state: :monitoring, reason: :toggle_off, started_at: turned_off_at,
        changed_by_id: changed_by_id)
    end

    print '.'
  end
end
