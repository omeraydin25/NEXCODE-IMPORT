# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Analytics::CycleAnalytics::Stage, feature_category: :value_stream_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group, organization: organization) }

  describe 'validations' do
    subject { build(:cycle_analytics_stage, namespace: group) }

    it { is_expected.to validate_uniqueness_of(:name).scoped_to([:group_id, :group_value_stream_id]) }

    it 'validates count of stages per value stream' do
      stub_const("#{described_class.name}::MAX_STAGES_PER_VALUE_STREAM", 1)
      value_stream = create(:cycle_analytics_value_stream, name: 'test')
      create(:cycle_analytics_stage, name: "stage 1", value_stream: value_stream)

      new_stage = build(:cycle_analytics_stage, name: "stage 2", value_stream: value_stream)

      expect do
        new_stage.save!
      end.to raise_error(ActiveRecord::RecordInvalid,
        _('Validation failed: Value stream Maximum number of stages per value stream exceeded'))
    end

    describe 'count of stages per top-level namespace' do
      let_it_be(:sub_group) { create(:group, organization: organization, parent: group) }
      let_it_be(:project) { create(:project, organization: organization, group: sub_group) }

      let!(:sub_group_stage) { create(:cycle_analytics_stage, namespace: sub_group) }
      let!(:project_stage) { create(:cycle_analytics_stage, project: project) }

      before do
        stub_const("#{described_class.name}::MAX_STAGES_PER_HIERARCHY", 2)
      end

      it 'rejects a new stage once the hierarchy holds the maximum, counting subgroups and projects' do
        new_stage = build(:cycle_analytics_stage, namespace: group)

        expect(new_stage).not_to be_valid
        expect(new_stage.errors[:namespace])
          .to include(_('Maximum number of stages per top-level namespace exceeded'))
      end

      it 'allows a new stage in another hierarchy' do
        new_stage = build(:cycle_analytics_stage, namespace: create(:group, organization: organization))

        expect(new_stage).to be_valid
      end

      it 'keeps a persisted stage valid when re-validated for create' do
        expect(project_stage.valid?(:create)).to be(true)
      end

      it 'rejects a new stage in a personal namespace hierarchy once it holds the maximum' do
        user = create(:user, :with_namespace, organization: organization)
        personal_project = create(:project, namespace: user.namespace, organization: organization)
        create_list(:cycle_analytics_stage, 2, project: personal_project)

        new_stage = build(:cycle_analytics_stage, project: personal_project)

        expect(new_stage).not_to be_valid
      end

      context 'when several new stages are saved together' do
        before do
          stub_const("#{described_class.name}::MAX_STAGES_PER_HIERARCHY", 3)
        end

        it 'counts the unsaved stages towards the maximum' do
          value_stream = build(:cycle_analytics_value_stream, namespace: group, stages: [
            build(:cycle_analytics_stage, namespace: group, name: 'stage 1'),
            build(:cycle_analytics_stage, namespace: group, name: 'stage 2')
          ])

          expect(value_stream).not_to be_valid
          expect(value_stream.errors.full_messages)
            .to include(a_string_including(_('Maximum number of stages per top-level namespace exceeded')))
        end

        it 'allows a single new stage that fits under the maximum' do
          expect(build(:cycle_analytics_stage, namespace: group)).to be_valid
        end

        context 'when the same update also removes stages' do
          let_it_be_with_reload(:value_stream) { create(:cycle_analytics_value_stream, namespace: group) }
          let_it_be(:removed_stage) { create(:cycle_analytics_stage, namespace: group, value_stream: value_stream) }

          def new_stage_attributes(name)
            attributes_for(:cycle_analytics_stage, name: name).merge(namespace: group)
          end

          it 'does not count the stages marked for destruction' do
            value_stream.assign_attributes(stages_attributes: [
              { id: removed_stage.id, _destroy: '1' },
              new_stage_attributes('replacement')
            ])

            expect(value_stream).to be_valid
          end

          it 'rejects more new stages than removed ones' do
            value_stream.assign_attributes(stages_attributes: [
              { id: removed_stage.id, _destroy: '1' },
              new_stage_attributes('replacement 1'),
              new_stage_attributes('replacement 2')
            ])

            expect(value_stream).not_to be_valid
          end
        end
      end

      context 'when the vsa_hierarchy_stage_limit feature flag is disabled' do
        before do
          stub_feature_flags(vsa_hierarchy_stage_limit: false)
        end

        it 'allows a new stage' do
          new_stage = build(:cycle_analytics_stage, namespace: group)

          expect(new_stage).to be_valid
        end
      end
    end
  end

  describe 'editing a stage' do
    let(:changed_events) do
      {
        start_event_identifier: :merge_request_merged,
        end_event_identifier: :merge_request_first_deployed_to_production
      }
    end

    let(:stage) do
      create(:cycle_analytics_stage, namespace: group,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
    end

    before do
      stage.stage_aggregation.update!(
        last_completed_at: 1.hour.ago, last_run_at: 1.hour.ago,
        last_issues_id: 1, last_issues_updated_at: 1.day.ago,
        last_merge_requests_id: 2, last_merge_requests_updated_at: 1.day.ago)
    end

    it 'restarts the backfill when the events change the stage event hash' do
      expect { stage.update!(changed_events) }
        .to change { stage.stage_aggregation.reload.last_completed_at }.to(nil)

      aggregation = stage.stage_aggregation
      expect(aggregation).to have_attributes(
        last_run_at: nil, last_issues_id: nil, last_issues_updated_at: nil,
        last_merge_requests_id: nil, last_merge_requests_updated_at: nil, enabled: true)
    end

    it 'keeps the backfill when only the name changes' do
      expect { stage.update!(name: 'renamed') }.not_to change { stage.stage_aggregation.reload.attributes }
    end

    it 'keeps the backfill when the feature flag is disabled' do
      stub_feature_flags(vsa_reset_stage_aggregation_on_hash_change: false)

      expect { stage.update!(changed_events) }
        .not_to change { stage.stage_aggregation.reload.last_completed_at }
    end

    it 'reads the feature flag for the root ancestor, not the stage namespace' do
      sub_group = create(:group, organization: organization, parent: group)
      sub_group_stage = create(:cycle_analytics_stage, namespace: sub_group,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
      sub_group_stage.stage_aggregation.update!(last_completed_at: 1.hour.ago)
      stub_feature_flags(vsa_reset_stage_aggregation_on_hash_change: group)

      expect { sub_group_stage.update!(changed_events) }
        .to change { sub_group_stage.stage_aggregation.reload.last_completed_at }.to(nil)
    end

    it 'does not fail for a stage without an aggregation' do
      stage.stage_aggregation.destroy!

      expect { stage.reload.update!(changed_events) }
        .not_to raise_error
    end
  end

  describe '.share_lock_with_hash?' do
    let(:stage) { create(:cycle_analytics_stage, namespace: group) }

    it 'is true when the stage still has the hash' do
      expect(described_class.share_lock_with_hash?(stage.id, stage.stage_event_hash_id)).to be(true)
    end

    it 'is false for another hash' do
      expect(described_class.share_lock_with_hash?(stage.id, stage.stage_event_hash_id + 1)).to be(false)
    end

    it 'is false for a stage that does not exist' do
      expect(described_class.share_lock_with_hash?(non_existing_record_id, stage.stage_event_hash_id)).to be(false)
    end

    it 'locks the row with FOR SHARE' do
      recorder = ActiveRecord::QueryRecorder.new { described_class.share_lock_with_hash?(stage.id, 1) }

      expect(recorder.log).to include(a_string_matching(/FOR SHARE/))
    end
  end

  describe 'backfill of a new stage' do
    let_it_be(:sub_group) { create(:group, organization: organization, parent: group) }
    let(:events) { { start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged } }

    def create_stage(namespace, name, **attrs)
      create(:cycle_analytics_stage, name: name, namespace: namespace, **events, **attrs)
    end

    def complete_backfill(stage)
      stage.stage_aggregation.update!(last_completed_at: Time.current)
    end

    context 'when an ancestor stage with the same events has a completed backfill' do
      before do
        complete_backfill(create_stage(group, 'covering'))
      end

      it 'marks the new stage backfill as completed' do
        stage = create_stage(sub_group, 'new')

        expect(stage.stage_aggregation.last_completed_at).to be_present
      end

      it 'still backfills a stage with different events' do
        stage = create(:cycle_analytics_stage, name: 'other', namespace: sub_group,
          start_event_identifier: :merge_request_merged,
          end_event_identifier: :merge_request_first_deployed_to_production)

        expect(stage.stage_aggregation.last_completed_at).to be_nil
      end

      it 'still backfills when the feature flag is disabled' do
        stub_feature_flags(vsa_skip_covered_stage_backfill: false)

        expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_nil
      end

      it 'reads the feature flag for the root ancestor, not the stage namespace' do
        stub_feature_flags(vsa_skip_covered_stage_backfill: group)

        expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_present
      end

      it 'still backfills when the flag is enabled only for another hierarchy' do
        stub_feature_flags(vsa_skip_covered_stage_backfill: create(:group, organization: organization))

        expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_nil
      end
    end

    it 'marks the new stage backfill as completed when the covering stage is in the same namespace' do
      complete_backfill(create_stage(sub_group, 'covering'))

      expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_present
    end

    it 'marks the new stage backfill as completed when the covering stage is in a grandparent' do
      sub_sub_group = create(:group, organization: organization, parent: sub_group)
      complete_backfill(create_stage(group, 'covering'))

      expect(create_stage(sub_sub_group, 'new').stage_aggregation.last_completed_at).to be_present
    end

    it 'marks a project stage backfill as completed when a group stage covers it' do
      project = create(:project, organization: organization, group: sub_group)
      complete_backfill(create_stage(group, 'covering'))

      stage = create(:cycle_analytics_stage, name: 'new', project: project, **events)

      expect(stage.stage_aggregation.last_completed_at).to be_present
    end

    it 'backfills when the covering stage backfill is not completed' do
      create_stage(group, 'covering')

      expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_nil
    end

    it 'backfills when the matching stage is only in a descendant namespace' do
      complete_backfill(create_stage(sub_group, 'descendant'))

      expect(create_stage(group, 'new').stage_aggregation.last_completed_at).to be_nil
    end

    it 'backfills when the matching stage is in a sibling namespace' do
      sibling = create(:group, organization: organization, parent: group)
      complete_backfill(create_stage(sibling, 'sibling'))

      expect(create_stage(sub_group, 'new').stage_aggregation.last_completed_at).to be_nil
    end
  end

  describe 'associations' do
    it { is_expected.to belong_to(:namespace).required }
    it { is_expected.to belong_to(:value_stream) }
  end

  it_behaves_like 'value stream analytics namespace models' do
    let(:factory_name) { :cycle_analytics_stage }
  end

  it_behaves_like 'value stream analytics stage' do
    let(:factory) { :cycle_analytics_stage }
    let(:parent) { create(:group) }
    let(:parent_name) { :namespace }
  end

  describe '.distinct_stages_within_hierarchy' do
    let_it_be(:group) { create(:group) }
    let_it_be(:sub_group) { create(:group, organization: group.organization, parent: group) }
    let_it_be(:project) { create(:project, organization: group.organization, group: sub_group).reload }

    before do
      # event identifiers are the same
      create(:cycle_analytics_stage, name: 'Stage A1', namespace: group,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
      create(:cycle_analytics_stage, name: 'Stage A2', namespace: sub_group,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
      create(:cycle_analytics_stage, name: 'Stage A3', namespace: sub_group,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)
      create(:cycle_analytics_stage, name: 'Stage A4', project: project,
        start_event_identifier: :merge_request_created, end_event_identifier: :merge_request_merged)

      create(:cycle_analytics_stage,
        name: 'Stage B1',
        namespace: group,
        start_event_identifier: :merge_request_last_build_started,
        end_event_identifier: :merge_request_last_build_finished)

      create(:cycle_analytics_stage, name: 'Stage C1', project: project,
        start_event_identifier: :issue_created, end_event_identifier: :issue_deployed_to_production)
      create(:cycle_analytics_stage, name: 'Stage C2', project: project,
        start_event_identifier: :issue_created, end_event_identifier: :issue_deployed_to_production)
    end

    it 'returns distinct stages by the event identifiers' do
      stages = described_class.distinct_stages_within_hierarchy(group).to_a

      expected_event_pairs = [
        %w[merge_request_created merge_request_merged],
        %w[merge_request_last_build_started merge_request_last_build_finished],
        %w[issue_created issue_deployed_to_production]
      ].sort

      current_event_pairs = stages.map do |stage|
        [stage.start_event_identifier, stage.end_event_identifier]
      end.sort

      expect(current_event_pairs).to eq(expected_event_pairs)
    end
  end
end
