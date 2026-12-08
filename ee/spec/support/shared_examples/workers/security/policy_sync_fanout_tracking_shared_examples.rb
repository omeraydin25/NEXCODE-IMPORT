# frozen_string_literal: true

# Requires `handle_event` and `expected_fanout`, a hash of the expected log fields
RSpec.shared_examples 'tracks the policy sync fan-out' do
  def fanout_count(trigger)
    Gitlab::Metrics.client.get(:gitlab_security_policies_sync_fanout_projects_total)&.get(trigger: trigger).to_i
  end

  it 'counts the enqueued projects by trigger', :prometheus do
    expect { handle_event }
      .to change { fanout_count(expected_fanout[:trigger]) }.by(expected_fanout[:projects_enqueued])
  end

  it 'logs the fan-out' do
    allow(Gitlab::AppJsonLogger).to receive(:info).and_call_original

    handle_event

    expect(Gitlab::AppJsonLogger).to have_received(:info).with(
      Labkit::Fields::CLASS_NAME => described_class.name,
      Labkit::Fields::LOG_MESSAGE => 'Security policy sync fan-out',
      configuration_id: nil, policy_count: nil, **expected_fanout
    ).once
  end
end
