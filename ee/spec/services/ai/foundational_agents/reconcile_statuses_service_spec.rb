# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FoundationalAgents::ReconcileStatusesService, feature_category: :ai_abstraction_layer do
  include_context 'with mocked Foundational Chat Agents'

  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:setting) do
    create(:namespace_ai_settings, namespace: group, foundational_agents_default_enabled: false)
  end

  let(:dry_run) { true }

  # The second chat agent: both readers of the effective state must keep it on, like Duo Chat.
  let(:mocked_foundational_chat_agents) do
    [
      foundational_duo_chat_agent, foundational_chat_agent_1, foundational_chat_agent_2,
      { id: 5, reference: 'agentic_chat', version: 'v1', name: 'Agentic Chat', description: 'chat' }
    ]
  end

  subject(:execute) { described_class.new(dry_run: dry_run).execute }

  before do
    stub_feature_flags(duo_group_agent_readiness_settings: false)
  end

  # Both readers of the effective state, since they special-case the chat agents on their own.
  def effective_agents
    group.reload
    references = ::Ai::FoundationalChatAgent.all.map(&:reference)

    {
      enabled: group.enabled_foundational_agents.map(&:reference),
      per_agent: references.index_with { |reference| group.foundational_agent_enabled?(reference) }
    }
  end

  shared_examples 'leaves the group alone' do
    it 'reports no group and writes nothing' do
      expect { execute }.not_to change { Ai::NamespaceFoundationalAgentStatus.count }

      expect(execute.payload).to eq(dry_run: dry_run, groups: [], skipped: [], failures: [])
      expect(setting.reload.foundational_agents_default_enabled).to be(false)
    end
  end

  context 'when the switch is off and an agent is explicitly on' do
    before do
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)
    end

    it 'reports the group and the agents it would turn off explicitly' do
      expect(execute).to be_success
      expect(execute.payload).to eq(
        dry_run: true,
        groups: [{ namespace_id: group.id, agents_turned_off: ['agent_2'] }],
        skipped: [],
        failures: []
      )
    end

    it 'writes nothing on a dry run' do
      expect { execute }.not_to change { Ai::NamespaceFoundationalAgentStatus.count }

      expect(setting.reload.foundational_agents_default_enabled).to be(false)
    end

    it 'logs the group' do
      expect(Gitlab::AppJsonLogger).to receive(:info).with(
        hash_including(
          Labkit::Fields::LOG_MESSAGE => 'Would reconcile foundational agent statuses with the switch',
          Labkit::Fields::GL_NAMESPACE_ID => group.id,
          'agents_turned_off' => ['agent_2']
        )
      )

      execute
    end

    context 'when writing' do
      let(:dry_run) { false }

      it 'turns the switch on and the other agents explicitly off' do
        expect { execute }.to change { Ai::NamespaceFoundationalAgentStatus.count }.by(1)

        expect(setting.reload.foundational_agents_default_enabled).to be(true)
        expect(group.foundational_agents_status_records.pluck(:reference, :enabled))
          .to contain_exactly(['agent_1', true], ['agent_2', false])
      end

      it 'finds nothing to do on the next run' do
        execute

        expect(described_class.new(dry_run: false).execute.payload[:groups]).to be_empty
      end

      it 'keeps the agents the group runs today once the switch gates every agent' do
        before_reconcile = effective_agents

        execute

        stub_feature_flags(duo_group_agent_readiness_settings: true)
        expect(effective_agents).to eq(before_reconcile)
      end

      context 'when a save from the settings page lands after the batch was loaded' do
        before do
          allow_next_instance_of(described_class) do |service|
            allow(service).to receive(:write!).and_wrap_original do |original, setting, written_group|
              create(:namespace_foundational_agent_statuses,
                namespace: written_group, reference: 'agent_2', enabled: true)

              original.call(setting, written_group)
            end
          end
        end

        it 'keeps the record it finds inside the transaction' do
          expect(execute.payload[:groups]).to contain_exactly({ namespace_id: group.id, agents_turned_off: [] })

          expect(setting.reload.foundational_agents_default_enabled).to be(true)
          expect(group.foundational_agents_status_records.pluck(:reference, :enabled))
            .to contain_exactly(['agent_1', true], ['agent_2', true])
        end
      end

      context 'when a save from the settings page turned the switch on after the batch was loaded' do
        before do
          allow_next_found_instance_of(Ai::NamespaceSetting) do |loaded_setting|
            allow(loaded_setting).to receive(:lock!).and_wrap_original do |original|
              loaded_setting.class.where(namespace_id: loaded_setting.namespace_id)
                .update_all(foundational_agents_default_enabled: true)

              original.call
            end
          end
        end

        it 'reports the group as skipped and leaves it as that save wrote it' do
          expect(execute.payload).to include(groups: [], skipped: [group.id], failures: [])

          expect(setting.reload.foundational_agents_default_enabled).to be(true)
          expect(group.foundational_agents_status_records.pluck(:reference)).to contain_exactly('agent_1')
        end
      end

      context 'when a save from the settings page lands between the read and the write' do
        let_it_be(:other_group) { create(:group) }

        before do
          create(:namespace_ai_settings, namespace: other_group, foundational_agents_default_enabled: false)
          create(:namespace_foundational_agent_statuses, namespace: other_group, reference: 'agent_1', enabled: true)

          allow_next_instance_of(described_class) do |service|
            allow(service).to receive(:missing_references).and_wrap_original do |original, read_group|
              references = original.call(read_group)
              if read_group == group
                create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_2', enabled: true)
              end

              references
            end
          end
        end

        it 'skips the group, reports it and reconciles the other groups' do
          expect(execute).to be_error
          expect(execute.payload[:groups].pluck(:namespace_id)).to contain_exactly(other_group.id)
          expect(execute.payload[:failures]).to contain_exactly(
            { namespace_id: group.id, error: a_string_including('Reference has already been taken') }
          )

          expect(setting.reload.foundational_agents_default_enabled).to be(false)
          expect(Ai::NamespaceSetting.find_by(namespace_id: other_group.id).foundational_agents_default_enabled)
            .to be(true)
        end
      end

      context 'when the groups span several batches' do
        let(:other_groups) { create_list(:group, 2) }

        before do
          stub_const("#{described_class}::BATCH_SIZE", 2)

          other_groups.each do |other_group|
            create(:namespace_ai_settings, namespace: other_group, foundational_agents_default_enabled: false)
            create(:namespace_foundational_agent_statuses, namespace: other_group, reference: 'agent_1', enabled: true)
          end
        end

        it 'reconciles every group exactly once, including the partial last batch' do
          group_ids = [group, *other_groups].map(&:id)

          expect(execute.payload[:groups].pluck(:namespace_id)).to match_array(group_ids)
          expect(Ai::NamespaceSetting.where(namespace_id: group_ids).pluck(:foundational_agents_default_enabled))
            .to all(be(true))
          expect(described_class.new(dry_run: false).execute.payload[:groups]).to be_empty
        end
      end

      context 'when every agent already has a record' do
        before do
          create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_2', enabled: false)
        end

        it 'only turns the switch on' do
          expect { execute }.not_to change { Ai::NamespaceFoundationalAgentStatus.count }

          expect(setting.reload.foundational_agents_default_enabled).to be(true)
          expect(execute.payload[:groups]).to contain_exactly({ namespace_id: group.id, agents_turned_off: [] })
        end
      end

      context 'when the settings page hides an agent from the group' do
        context 'with an Ultimate-only agent and no license' do
          let(:foundational_chat_agent_2) { super().merge(ultimate_only: true) }

          it 'writes no record for it, so a save of the page cannot drop one' do
            expect { execute }.not_to change { Ai::NamespaceFoundationalAgentStatus.count }

            expect(setting.reload.foundational_agents_default_enabled).to be(true)
            expect(execute.payload[:groups]).to contain_exactly({ namespace_id: group.id, agents_turned_off: [] })
          end

          it 'writes the record once the group is licensed' do
            stub_licensed_features(ai_features: true)

            expect(execute.payload[:groups])
              .to contain_exactly({ namespace_id: group.id, agents_turned_off: ['agent_2'] })
          end
        end

        context 'with the Orbit agent and no Knowledge Graph service' do
          let(:foundational_chat_agent_2) { super().merge(reference: 'orbit_agent') }

          before do
            allow(::Analytics::KnowledgeGraph).to receive(:service_configured?).and_return(false)
          end

          it 'writes no record for it' do
            expect { execute }.not_to change { Ai::NamespaceFoundationalAgentStatus.count }

            expect(execute.payload[:groups]).to contain_exactly({ namespace_id: group.id, agents_turned_off: [] })
          end
        end
      end
    end
  end

  context 'when the switch was never set' do
    before do
      setting.update!(foundational_agents_default_enabled: nil)
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)
    end

    it 'treats NULL as off and reconciles the group' do
      expect(described_class.new(dry_run: false).execute.payload[:groups])
        .to contain_exactly({ namespace_id: group.id, agents_turned_off: ['agent_2'] })

      expect(setting.reload.foundational_agents_default_enabled).to be(true)
      expect(group.foundational_agents_status_records.pluck(:reference, :enabled))
        .to contain_exactly(['agent_1', true], ['agent_2', false])
    end
  end

  context 'when the flag already reached the group' do
    let_it_be(:other_group) { create(:group) }

    let(:dry_run) { false }

    before do
      stub_feature_flags(duo_group_agent_readiness_settings: group)
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)
      create(:namespace_ai_settings, namespace: other_group, foundational_agents_default_enabled: false)
      create(:namespace_foundational_agent_statuses, namespace: other_group, reference: 'agent_1', enabled: true)
    end

    it 'leaves its switch off, which gates every agent there on purpose, and reconciles the other groups' do
      expect(execute.payload[:groups].pluck(:namespace_id)).to contain_exactly(other_group.id)

      expect(setting.reload.foundational_agents_default_enabled).to be(false)
      expect(group.foundational_agents_status_records.pluck(:reference)).to contain_exactly('agent_1')
    end
  end

  context 'when the switch is off and no agent is explicitly on' do
    before do
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: false)
    end

    it_behaves_like 'leaves the group alone'
  end

  context 'when the switch is on' do
    before do
      setting.update!(foundational_agents_default_enabled: true)
      create(:namespace_foundational_agent_statuses, namespace: group, reference: 'agent_1', enabled: true)
    end

    it 'reports no group' do
      expect(execute.payload[:groups]).to be_empty
    end
  end

  context 'when the group is a subgroup' do
    let_it_be(:subgroup) { create(:group, parent: group) }

    before do
      create(:namespace_ai_settings, namespace: subgroup, foundational_agents_default_enabled: false)
      create(:namespace_foundational_agent_statuses, namespace: subgroup, reference: 'agent_1', enabled: true)
    end

    it_behaves_like 'leaves the group alone'
  end
end
