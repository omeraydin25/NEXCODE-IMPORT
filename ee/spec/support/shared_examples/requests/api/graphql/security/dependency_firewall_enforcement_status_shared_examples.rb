# frozen_string_literal: true

# Requires `top_level_group`, and `enforcement_status`, which runs the query and returns the status.
# Times are relative to now, so the caller freezes the clock.
RSpec.shared_examples 'a dependency firewall monitoring status of the top-level group' do
  let(:status_changer) { create(:user) }

  before do
    top_level_group.namespace_settings.update!(dependency_firewall_enabled: false)
    create(:dependency_firewall_enforcement_period, namespace_id: top_level_group.id,
      started_at: 5.days.ago, ended_at: 2.days.ago)
    create(:dependency_firewall_enforcement_period, :monitoring, namespace_id: top_level_group.id,
      started_at: 2.days.ago, changed_by_id: status_changer.id)
  end

  it 'returns monitoring because the setting was turned off, since then and by whom', :aggregate_failures do
    status = enforcement_status

    expect(status).to include('state' => 'MONITORING', 'reason' => 'TOGGLE_OFF',
      'changedBy' => { 'id' => status_changer.to_global_id.to_s })
    expect(Time.zone.parse(status['since'])).to eq(2.days.ago)
  end
end
