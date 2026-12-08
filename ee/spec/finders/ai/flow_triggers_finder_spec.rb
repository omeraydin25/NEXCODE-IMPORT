# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::FlowTriggersFinder, feature_category: :duo_agent_platform do
  include_context 'with scheduled triggers available'

  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project, :in_group) }

  let_it_be(:event_trigger) do
    create(:ai_flow_trigger, project: project, description: 'Bravo trigger', config_path: 'configs/review.yml',
      created_at: 3.days.ago, updated_at: 1.day.ago)
  end

  let_it_be(:inactive_trigger) do
    create(:ai_flow_trigger, :inactive, project: project, description: 'alpha trigger',
      event_types: [::Ai::FlowTrigger::EVENT_TYPES[:assign]], created_at: 2.days.ago, updated_at: 3.days.ago)
  end

  let!(:scheduled_trigger) do
    item = create(:ai_catalog_flow, name: 'Weekly risk flow')
    consumer = create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: item)

    create(:ai_flow_trigger, :autonomous, project: project, ai_catalog_item_consumer: consumer,
      description: 'charlie trigger', created_at: 1.day.ago, updated_at: 2.days.ago)
  end

  let_it_be(:other_project_trigger) { create(:ai_flow_trigger) }

  subject(:triggers) { described_class.new(project, params).execute }

  where(:params, :expected) do
    {}                                                         | %i[scheduled_trigger inactive_trigger event_trigger]
    { ids: [] }                                                | []
    { kind: :scheduled }                                       | %i[scheduled_trigger]
    { kind: :event }                                           | %i[inactive_trigger event_trigger]
    { active: true }                                           | %i[scheduled_trigger event_trigger]
    { active: false }                                          | %i[inactive_trigger]
    { event_type: ::Ai::FlowTrigger::EVENT_TYPES[:assign] }    | %i[inactive_trigger]
    { search: 'BRAVO' }                                        | %i[event_trigger]
    { search: 'review' }                                       | %i[event_trigger]
    { search: 'weekly risk' }                                  | %i[scheduled_trigger]
    { search: '%' }                                            | []
    { sort: :name_asc }                                        | %i[inactive_trigger event_trigger scheduled_trigger]
    { sort: :name_desc }                                       | %i[scheduled_trigger event_trigger inactive_trigger]
    { sort: :created_asc }                                     | %i[event_trigger inactive_trigger scheduled_trigger]
    { sort: :updated_asc }                                     | %i[inactive_trigger scheduled_trigger event_trigger]
    { sort: :updated_desc }                                    | %i[event_trigger scheduled_trigger inactive_trigger]
  end

  with_them do
    it 'returns the matching triggers in order' do
      expect(triggers).to eq(expected.map { |name| public_send(name) })
    end
  end

  context 'with triggers inherited from the root group' do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:project) { create(:project, group: create(:group, parent: root_group)) }

    let_it_be(:own_trigger) do
      create(:ai_flow_trigger, project: project, description: 'Delta own', created_at: 3.days.ago,
        updated_at: 1.day.ago)
    end

    let_it_be(:inherited_trigger) do
      create(:ai_flow_trigger, :for_inheritance_consumer, group: root_group, description: 'echo inherited',
        created_at: 2.days.ago, updated_at: 3.days.ago)
    end

    let_it_be(:inactive_inherited_trigger) do
      create(:ai_flow_trigger, :for_inheritance_consumer, :inactive, group: root_group,
        description: 'bravo inherited', event_types: [::Ai::FlowTrigger::EVENT_TYPES[:assign]],
        created_at: 1.day.ago, updated_at: 2.days.ago)
    end

    let_it_be(:other_root_trigger) { create(:ai_flow_trigger, :for_inheritance_consumer) }

    # Keeps the outer scheduled trigger out of this project.
    let(:scheduled_trigger) { nil }

    where(:params, :expected) do
      {}                  | %i[inactive_inherited_trigger inherited_trigger own_trigger]
      { active: false }   | %i[inactive_inherited_trigger]
      { sort: :name_asc } | %i[inactive_inherited_trigger own_trigger inherited_trigger]
    end

    with_them do
      it 'returns own and inherited triggers in order' do
        expect(triggers).to eq(expected.map { |name| public_send(name) })
      end
    end

    it 'filters inherited triggers by ID' do
      expect(described_class.new(project, ids: [inherited_trigger.id, other_root_trigger.id]).execute)
        .to contain_exactly(inherited_trigger)
    end
  end

  context 'with a security policy trigger' do
    let_it_be(:policy_project) { create(:project) }

    # Only the system creates these triggers, so the fixture skips the target validations.
    let_it_be(:policy_trigger) do
      build(:ai_flow_trigger, project: policy_project,
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:security_policy]]).tap { |trigger| trigger.save!(validate: false) }
    end

    it 'lists it under neither the scheduled nor the event kind' do
      expect(described_class.new(policy_project, { kind: :event }).execute).to be_empty
      expect(described_class.new(policy_project, { kind: :scheduled }).execute).to be_empty
      expect(described_class.new(policy_project, {}).execute).to contain_exactly(policy_trigger)
    end
  end

  context 'when filtering by the merge request event type' do
    let_it_be(:merge_request_project) { create(:project) }

    let_it_be(:merge_request_trigger) do
      create(:ai_flow_trigger, project: merge_request_project,
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request]])
    end

    let_it_be(:ready_trigger) do
      create(:ai_flow_trigger, project: merge_request_project,
        event_types: [::Ai::FlowTrigger::EVENT_TYPES[:merge_request_ready]])
    end

    before_all do
      create(:ai_flow_trigger, project: merge_request_project)
    end

    it 'also returns triggers for the folded merge request actions' do
      triggers = described_class.new(
        merge_request_project, event_type: ::Ai::FlowTrigger::EVENT_TYPES[:merge_request]
      ).execute

      expect(triggers).to contain_exactly(merge_request_trigger, ready_trigger)
    end
  end
end
