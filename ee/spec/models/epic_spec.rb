# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  describe 'default values' do
    it { expect(subject.color).to eq(Epic::DEFAULT_COLOR) }
  end

  describe 'modules' do
    subject { described_class }

    it_behaves_like 'AtomicInternalId' do
      let(:group) { create(:group) }
      let(:internal_id_attribute) { :iid }
      let(:work_item) { create(:work_item, :group_level, namespace: group) }
      let(:instance) { build(:epic, group: group, work_item: work_item) }
      let(:scope) { :group }
      let(:scope_attrs) { { namespace: instance.group } }
      let(:usage) { :issues }
    end

    describe 'IID tracking during import' do
      let_it_be(:group, freeze: true) { create(:group) }
      let(:epic) { build(:epic, group: group) }

      context 'when iid is set externally' do
        before do
          epic.iid = 100
        end

        it 'calls InternalId.track_greatest' do
          expect(InternalId).to receive(:track_greatest).and_call_original

          epic.save!
        end

        context 'and importing is true' do
          before do
            epic.importing = true
          end

          it 'does not call InternalId.track_greatest' do
            expect(InternalId).not_to receive(:track_greatest)

            epic.save!
          end
        end
      end
    end
  end

  describe '#close' do
    subject(:epic) { create(:epic, state: 'opened') }

    it 'sets closed_at to Time.current when an epic is closed' do
      expect { epic.close }.to change { epic.closed_at }.from(nil)
    end

    it 'changes the state to closed' do
      expect { epic.close }.to change { epic.state }.from('opened').to('closed')
    end
  end

  describe '#reopen' do
    subject(:epic) { create(:epic, state: 'closed', closed_at: Time.current, closed_by: user) }

    it 'sets closed_at to nil when an epic is reopend' do
      expect { epic.reopen }.to change { epic.closed_at }.to(nil)
    end

    it 'sets closed_by to nil when an epic is reopend' do
      expect { epic.reopen }.to change { epic.closed_by }.from(user).to(nil)
    end

    it 'changes the state to opened' do
      expect { epic.reopen }.to change { epic.state }.from('closed').to('opened')
    end
  end

  describe '#to_reference' do
    let_it_be(:group) { create(:group, path: 'group-a') }
    let_it_be(:subgroup) { create(:group) }
    let_it_be(:group_project) { create(:project, group: group) }
    let_it_be(:subgroup_project) { create(:project, group: subgroup) }
    let_it_be(:other_project) { create(:project) }
    let_it_be(:epic) { create(:epic, iid: 1, group: group) }

    context 'when nil argument' do
      it 'returns epic id' do
        expect(epic.to_reference).to eq('&1')
      end
    end

    context 'when from argument equals epic group' do
      it 'returns epic id' do
        expect(epic.to_reference(epic.group)).to eq('&1')
      end
    end

    context 'when from argument is a group different from epic group' do
      it 'returns complete path to the epic' do
        expect(epic.to_reference(create(:group))).to eq('group-a&1')
      end
    end

    context 'when from argument is a project under the epic group' do
      it 'returns epic id' do
        expect(epic.to_reference(group_project)).to eq('&1')
      end
    end

    context 'when from argument is a project under the epic subgroup' do
      it 'returns complete path to the epic' do
        expect(epic.to_reference(subgroup_project)).to eq('group-a&1')
      end
    end

    context 'when from argument is a project in another group' do
      it 'returns complete path to the epic' do
        expect(epic.to_reference(other_project)).to eq('group-a&1')
      end
    end

    context 'when full is true' do
      it 'returns complete path to the epic' do
        expect(epic.to_reference(full: true)).to             eq('group-a&1')
        expect(epic.to_reference(epic.group, full: true)).to eq('group-a&1')
        expect(epic.to_reference(group, full: true)).to      eq('group-a&1')
        expect(epic.to_reference(group_project, full: true)).to eq('group-a&1')
      end
    end

    it 'avoids additional SQL queries' do
      epic # pre-create the epic

      recorder = ActiveRecord::QueryRecorder.new { epic.to_reference(project) }

      expect(recorder.count).to be_zero
    end
  end

  context 'mentioning other objects' do
    let(:epic) { create(:epic, group: group) }

    let(:project) { create(:project, :repository, :public) }
    let(:mentioned_issue) { create(:issue, project: project) }
    let(:mentioned_mr)     { create(:merge_request, source_project: project) }
    let(:mentioned_commit) { project.commit("HEAD~1") }

    let(:backref_text) { "epic #{epic.to_reference}" }
    let(:ref_text) do
      <<-MSG.strip_heredoc
        These are simple references:
          Issue:  #{mentioned_issue.to_reference(group)}
          Merge Request:  #{mentioned_mr.to_reference(group)}
          Commit: #{mentioned_commit.to_reference(group)}

        This is a self-reference and should not be mentioned at all:
          Self: #{backref_text}
      MSG
    end

    before do
      epic.update!(description: ref_text)
    end

    it 'creates new system notes for cross references' do
      [mentioned_issue, mentioned_mr, mentioned_commit].each do |newref|
        expect(SystemNoteService).to receive(:cross_reference)
          .with(newref, epic, epic.author)
      end

      epic.create_new_cross_references!(epic.author)
    end
  end

  it_behaves_like 'versioned description'

  describe '#usage_ping_record_epic_creation' do
    it 'records epic creation after saving' do
      expect(::Gitlab::UsageDataCounters::EpicActivityUniqueCounter).to receive(:track_epic_created_action).with(author: user, namespace: group)

      create(:epic, author_id: user.id, group: group)
    end
  end

  context 'with coloured epics' do
    using RSpec::Parameterized::TableSyntax

    where(:epic_color, :expected_text_color) do
      ::EE::Epic::DEFAULT_COLOR | ::Gitlab::Color.of('#FFFFFF')
      ::Gitlab::Color.of('#FFFFFF') | ::Gitlab::Color.of('#1F1E24')
      ::Gitlab::Color.of('#000000') | ::Gitlab::Color.of('#FFFFFF')
    end

    with_them do
      it 'returns correct text color' do
        epic = build(:epic, color: epic_color)

        expect(epic.text_color).to be_color(expected_text_color)
      end
    end
  end

  describe '#participants' do
    it_behaves_like 'issuable participants' do
      let_it_be(:issuable_parent) { create(:group, :public) }
      let_it_be_with_refind(:issuable) { create(:epic, group: issuable_parent) }

      let(:params) { { noteable: issuable } }
    end
  end

  describe '#expire_etag_cache' do
    it 'expires etag cache when epic is changed' do
      epic = create(:epic, group: group)

      expect_next_instance_of(Gitlab::EtagCaching::Store) do |instance|
        expect(instance).to receive(:touch)
          .with(Gitlab::Routing.url_helpers.realtime_changes_group_epic_path(group, epic))
      end

      epic.update!(title: 'new title')
    end
  end

  context 'with exportable associations' do
    let_it_be(:group) { create(:group, :private) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:parent_epic) { create(:epic, group: group) }

    let_it_be_with_reload(:resource) { create(:epic, group: group, parent: parent_epic) }

    it_behaves_like 'an exportable', restricted_association: :parent
  end

  describe '#sync_work_item_updated_at' do
    let_it_be(:epic) { create(:epic, group: group) }

    it 'updates the updated_at column on the work item' do
      expect(epic.work_item).to receive(:update_column).with(:updated_at, epic.updated_at).once

      epic.sync_work_item_updated_at
    end
  end

  describe '#icon_name' do
    let(:epic) { build(:epic, group: group) }

    it 'returns the epic icon name' do
      expect(epic.icon_name).to eq('work-item-epic')
    end
  end
end
