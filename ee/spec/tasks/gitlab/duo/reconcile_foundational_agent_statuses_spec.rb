# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'gitlab:duo:reconcile_foundational_agent_statuses', :silence_stdout,
  feature_category: :ai_abstraction_layer do
  include_context 'with mocked Foundational Chat Agents'

  let!(:group) { create(:group) }
  let!(:setting) { create(:namespace_ai_settings, namespace: group, foundational_agents_default_enabled: false) }

  before do
    Rake.application.rake_require 'tasks/gitlab/duo'
    stub_feature_flags(duo_group_agent_readiness_settings: false)
    create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)
  end

  def run
    run_rake_task('gitlab:duo:reconcile_foundational_agent_statuses')
  end

  it 'reports the groups and writes nothing by default' do
    expect { run }.to output(
      /Would reconcile 1 top-level group\(s\)\.\n  namespace #{group.id}: switch on, explicit Off for agent_2\n/
    ).to_stdout

    expect(setting.reload.foundational_agents_default_enabled).to be(false)
    expect(group.foundational_agents_status_records.count).to eq(1)
  end

  it 'says how to write the changes' do
    expect { run }.to output(/Dry run\. Run again with DRY_RUN=false/).to_stdout
  end

  context 'when every agent already has a record' do
    before do
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_2', enabled: false)
    end

    it 'says that only the switch changes' do
      expect { run }.to output(/switch on, explicit Off for none, every agent already has a record/).to_stdout
    end
  end

  context 'with DRY_RUN=false' do
    before do
      stub_env('DRY_RUN', 'false')
    end

    it 'reconciles the groups' do
      expect { run }.to output(/Reconciled 1 top-level group\(s\)\./).to_stdout

      expect(setting.reload.foundational_agents_default_enabled).to be(true)
      expect(group.foundational_agents_status_records.pluck(:reference, :enabled))
        .to contain_exactly(['agent_1', true], ['agent_2', false])
    end

    context 'when a save turned a switch on while the task ran' do
      before do
        allow_next_instance_of(Ai::FoundationalAgents::ReconcileStatusesService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.success(payload: { dry_run: false, groups: [], skipped: [group.id], failures: [] })
          )
        end
      end

      it 'prints the skipped group' do
        expect { run }
          .to output(/namespace #{group.id}: skipped, a save turned its switch on in the meantime/).to_stdout
      end
    end

    context 'when a group could not be reconciled' do
      before do
        allow_next_instance_of(Ai::FoundationalAgents::ReconcileStatusesService) do |service|
          allow(service).to receive(:execute).and_return(
            ServiceResponse.error(
              message: '1 group(s) could not be reconciled',
              payload: {
                dry_run: false,
                groups: [],
                skipped: [],
                failures: [{ namespace_id: group.id, error: 'Validation failed: Reference has already been taken' }]
              }
            )
          )
        end
      end

      it 'prints the failure and exits non-zero' do
        expect { run }.to raise_error(SystemExit)
          .and output(/namespace #{group.id}: skipped, Validation failed: Reference has already been taken/).to_stdout
      end
    end
  end
end
