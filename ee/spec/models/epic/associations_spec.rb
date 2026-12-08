# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from epic_spec.rb by topic
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }

  describe 'associations' do
    subject { build(:epic) }

    it { is_expected.to belong_to(:author).class_name('User') }
    it { is_expected.to belong_to(:assignee).class_name('User') }
    it { is_expected.to belong_to(:group) }
    it { is_expected.to belong_to(:parent) }
    it { is_expected.to belong_to(:work_item).with_foreign_key('issue_id').inverse_of(:synced_epic) }

    it 'optionally belongs to a work item parent link' do
      is_expected.to belong_to(:work_item_parent_link).class_name('WorkItems::ParentLink')
        .optional(true).inverse_of(:epic)
    end

    it { is_expected.to have_many(:epic_issues) }
    it { is_expected.to have_many(:user_mentions).class_name('EpicUserMention') }
    it { is_expected.to have_many(:boards_epic_user_preferences).class_name('Boards::EpicUserPreference').inverse_of(:epic) }
    it { is_expected.to have_many(:epic_board_positions).class_name('Boards::EpicBoardPosition').inverse_of(:epic) }

    context 'award_emoji' do
      let_it_be_with_refind(:epic) { create(:epic) }
      let_it_be_with_refind(:work_item) { epic.work_item }
      let_it_be(:emoji_1) { create(:award_emoji, :upvote, awardable: work_item, user: create(:user)) }
      let_it_be(:emoji_2) { create(:award_emoji, :downvote, awardable: epic, user: create(:user)) }

      it 'delegates award emoji to work item', :aggregate_failures do
        expect(epic.award_emoji.pluck(:name)).to match_array([AwardEmoji::THUMBS_UP, AwardEmoji::THUMBS_DOWN])
        expect(work_item.award_emoji.pluck(:name)).to match_array([AwardEmoji::THUMBS_UP, AwardEmoji::THUMBS_DOWN])
      end

      it 'reads participants from award emoji on work item' do
        expect(epic.participants).to match_array([epic.author, emoji_1.user, emoji_2.user])
        expect(work_item.participants).to match_array([work_item.author, emoji_1.user, emoji_2.user])
      end

      it 'counts the emoji names of the work item for the names limit' do
        stub_const('Awardable::MAX_AWARD_EMOJI_NAMES', 2)

        expect(epic.award_emoji_names_limit_reached?('rocket')).to be(true)
      end

      describe '#find' do
        it 'delegates find to work item award emoji' do
          expect(epic.award_emoji.find(emoji_1.id)).to eq(emoji_1)
          expect(epic.award_emoji.find(emoji_2.id)).to eq(emoji_2)
          expect(work_item.award_emoji.find(emoji_1.id)).to eq(emoji_1)
          expect(work_item.award_emoji.find(emoji_2.id)).to eq(emoji_2)
        end
      end

      context 'when epic is deleted' do
        let_it_be_with_refind(:epic) { create(:epic) }
        let_it_be_with_reload(:work_item) { epic.work_item }
        let_it_be(:emoji_1) { create(:award_emoji, awardable: work_item) }
        let_it_be(:emoji_2) { create(:award_emoji, awardable: work_item) }
        let_it_be(:emoji_3) { create(:award_emoji, awardable: work_item) }
        let_it_be(:emoji_4) { create(:award_emoji) } # Not to be deleted

        it 'deletes award emoji when work item is destroyed' do
          expect { epic.destroy! }.to change { ::AwardEmoji.count }.by(-3)
          expect(emoji_4.reload).to be_persisted
        end
      end
    end
  end

  context 'with unified associations' do
    context 'with label_links' do
      let_it_be(:label1) { create(:group_label, group: group, title: 'epic-label-1') }
      let_it_be(:label2) { create(:group_label, group: group, title: 'epic-label-2') }
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:epic_label_link) { create(:label_link, label: label1, target: epic) }
      let_it_be(:epic_work_item_label_link) { create(:label_link, label: label2, target: work_item) }

      context 'when labels are fetched from the epic and epic work item' do
        it 'returns epic and epic work item label_links' do
          expect(epic.reload.label_links).to match_array([epic_label_link, epic_work_item_label_link])
          expect(work_item.reload.label_links).to match_array([epic_label_link, epic_work_item_label_link])
        end

        it 'returns epic and epic work item label_links queried by id' do
          expect(epic.reload.label_links.find(epic_label_link.id)).to eq(epic_label_link)
          expect(work_item.reload.label_links.find(epic_label_link.id)).to eq(epic_label_link)
        end
      end

      describe '#label_links.scope' do
        it 'returns work_item label_links when work_item exists' do
          expect(epic.label_links.scope).to eq(work_item.label_links)
        end
      end
    end

    context 'with labels' do
      let_it_be_with_reload(:label1) { create(:group_label, group: group, title: 'epic-label-1') }
      let_it_be_with_reload(:label2) { create(:group_label, group: group, title: 'epic-label-2') }
      let_it_be(:epic) { create(:epic, group: group, labels: [label1]) }
      let_it_be(:work_item) { epic.work_item }

      before_all do
        work_item.labels << label2
      end

      context 'when labels are fetched from the epic and epic work item' do
        it 'returns epic and epic work item labels' do
          expect(epic.reload.labels).to match_array([label1, label2])
          expect(work_item.reload.labels).to match_array([label1, label2])
        end

        it 'returns epic and epic work item labels queried by id' do
          expect(epic.reload.labels.find(label1.id)).to eq(label1)
          expect(work_item.reload.labels.find(label1.id)).to eq(label1)
        end
      end

      describe '#labels.find with block' do
        it 'uses block form of find' do
          result = epic.labels.find { |l| l.id == label1.id }
          expect(result).to eq(label1)
        end
      end

      describe '#labels.scope' do
        it 'returns work_item labels when work_item exists' do
          expect(epic.labels.scope).to eq(work_item.labels)
        end
      end

      describe '#labels.<<' do
        it 'delegates to work_item.labels when work_item exists' do
          label3 = create(:group_label, group: group, title: 'epic-label-3')

          epic.labels << label3

          expect(work_item.reload.labels).to include(label3)
        end
      end

      describe '#label_ids' do
        it 'returns work_item label_ids when work_item exists' do
          expect(epic.reload.label_ids).to match_array(work_item.reload.label_ids)
        end
      end
    end

    context 'with award_emoji' do
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:emoji_1) { create(:award_emoji, :upvote, awardable: work_item) }
      let_it_be(:emoji_2) { create(:award_emoji, :downvote, awardable: work_item) }

      describe '#award_emoji' do
        it 'returns work_item award_emoji' do
          expect(epic.award_emoji).to match_array(work_item.award_emoji)
        end
      end

      describe '.awarded' do
        it 'finds epics where work item has emoji from user' do
          user = emoji_1.user

          expect(described_class.awarded(user, name: AwardEmoji::UPVOTE_NAME)).to include(epic)
          expect(described_class.awarded(user, name: AwardEmoji::DOWNVOTE_NAME)).not_to include(epic)
        end
      end

      describe '.not_awarded' do
        it 'excludes epics where work item has emoji from user' do
          user = emoji_1.user

          expect(described_class.not_awarded(user, name: AwardEmoji::UPVOTE_NAME)).not_to include(epic)
          expect(described_class.not_awarded(user, name: AwardEmoji::DOWNVOTE_NAME)).to include(epic)
        end
      end

      context 'for order_upvotes' do
        let_it_be(:epic_2) { create(:epic, group: group) }

        describe '.order_upvotes_desc' do
          it 'orders by work item upvotes descending' do
            expect(described_class.where(id: [epic.id, epic_2.id]).order_upvotes_desc).to eq([epic, epic_2])
          end
        end

        describe '.order_upvotes_asc' do
          it 'orders by work item upvotes ascending' do
            expect(described_class.where(id: [epic.id, epic_2.id]).order_upvotes_asc).to eq([epic_2, epic])
          end
        end

        describe '.order_downvotes_desc' do
          it 'orders by work item downvotes descending' do
            expect(described_class.where(id: [epic.id, epic_2.id]).order_downvotes_desc).to eq([epic, epic_2])
          end
        end
      end
    end

    context 'when work_item is nil' do
      let(:epic_without_work_item) do
        create(:epic, group: group).tap do |e|
          allow(e).to receive(:work_item).and_return(nil)
        end
      end

      describe '#award_emoji' do
        it 'returns empty relation' do
          expect(epic_without_work_item.award_emoji).to be_empty
        end
      end

      describe '#label_links' do
        it 'returns empty relation' do
          expect(epic_without_work_item.label_links).to be_empty
        end

        describe '#scope' do
          it 'returns LabelLink.none when work_item is nil' do
            expect(epic_without_work_item.label_links.scope).to eq(LabelLink.none)
          end
        end

        describe '#find' do
          it 'falls back to super and raises RecordNotFound' do
            expect { epic_without_work_item.label_links.find(non_existing_record_id) }
              .to raise_error(ActiveRecord::RecordNotFound)
          end
        end
      end

      describe '#labels' do
        it 'returns empty relation' do
          expect(epic_without_work_item.labels).to be_empty
        end

        describe '#scope' do
          it 'returns Label.none when work_item is nil' do
            expect(epic_without_work_item.labels.scope).to eq(Label.none)
          end
        end

        describe '#<<' do
          it 'returns self without delegating to work_item' do
            label = create(:group_label, group: group)

            result = epic_without_work_item.labels << label

            expect(result).to be_a(ActiveRecord::Associations::CollectionProxy)
          end
        end

        describe '#find' do
          it 'falls back to super and raises RecordNotFound' do
            expect { epic_without_work_item.labels.find(non_existing_record_id) }
              .to raise_error(ActiveRecord::RecordNotFound)
          end
        end
      end

      describe '#label_ids' do
        it 'returns empty array' do
          expect(epic_without_work_item.label_ids).to eq([])
        end
      end
    end

    context 'with notes' do
      let_it_be_with_reload(:epic) { create(:epic, group: group) }
      let_it_be_with_reload(:work_item) { epic.work_item }
      let_it_be(:note1) { create(:note, noteable: epic, note: 'first note on epic') }
      let_it_be(:note2) { create(:note, noteable: epic, note: 'second note on epic') }
      let_it_be(:note3) { create(:note, noteable: work_item, note: 'first note on epic work item') }

      context 'when notes are fetched from the epic and epic work item' do
        it 'returns epic and epic work item notes' do
          expect(epic.reload.notes).to match_array([note1, note2, note3])
          expect(work_item.reload.notes).to match_array([note1, note2, note3])

          expect(epic.reload.own_notes).to match_array([note1, note2])
          expect(work_item.reload.own_notes).to match_array([note3])
        end

        it 'returns epic and epic work item notes queried by id' do
          expect(epic.reload.notes.find(note1.id)).to eq(note1)
          expect(work_item.reload.notes.find(note1.id)).to eq(note1)
        end
      end
    end

    context 'with label resource events' do
      let_it_be(:label1) { create(:group_label, group: group, title: 'epic-label-1') }
      let_it_be(:label2) { create(:group_label, group: group, title: 'epic-label-2') }
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:label_resource_event1) { create(:resource_label_event, epic: epic, label: label1) }
      let_it_be(:label_resource_event2) { create(:resource_label_event, issue: work_item, label: label2) }

      context 'when label resource events are fetched from the epic and epic work item' do
        it 'returns epic and epic work item label events' do
          expect(epic.reload.resource_label_events).to match_array([label_resource_event1, label_resource_event2])
          expect(work_item.reload.resource_label_events).to match_array([label_resource_event1, label_resource_event2])

          expect(epic.reload.own_resource_label_events).to match_array([label_resource_event1])
          expect(work_item.reload.own_resource_label_events).to match_array([label_resource_event2])
        end

        it 'returns epic and epic work item label events queried by id' do
          expect(epic.reload.resource_label_events.find(label_resource_event1.id)).to eq(label_resource_event1)
          expect(work_item.reload.resource_label_events.find(label_resource_event1.id)).to eq(label_resource_event1)
        end
      end
    end

    context 'with state resource events' do
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:state_resource_event1) { create(:resource_state_event, epic: epic, state: :closed) }
      let_it_be(:state_resource_event2) { create(:resource_state_event, issue: work_item, state: :opened) }

      context 'when state resource events are fetched from the epic and epic work item' do
        it 'returns epic and epic work item state events' do
          expect(epic.reload.resource_state_events).to match_array([state_resource_event1, state_resource_event2])
          expect(work_item.reload.resource_state_events).to match_array([state_resource_event1, state_resource_event2])

          expect(epic.reload.own_resource_state_events).to match_array([state_resource_event1])
          expect(work_item.reload.own_resource_state_events).to match_array([state_resource_event2])
        end

        it 'returns epic and epic work item state events queried by id' do
          expect(epic.reload.resource_state_events.find(state_resource_event1.id)).to eq(state_resource_event1)
          expect(work_item.reload.resource_state_events.find(state_resource_event1.id)).to eq(state_resource_event1)
        end
      end
    end

    context 'with description versions' do
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:version1) { create(:description_version, epic: epic) }
      let_it_be(:version2) { create(:description_version, issue: work_item) }

      context 'when notes are fetched from the epic and epic work item' do
        it 'returns epic and epic work item notes' do
          expect(epic.reload.description_versions).to match_array([version1, version2])
          expect(work_item.reload.description_versions).to match_array([version1, version2])

          expect(epic.reload.own_description_versions).to match_array([version1])
          expect(work_item.reload.own_description_versions).to match_array([version2])
        end

        it 'returns epic and epic work item notes queried by id' do
          expect(epic.reload.description_versions.find(version1.id)).to eq(version1)
          expect(work_item.reload.description_versions.find(version1.id)).to eq(version1)
        end
      end
    end

    context 'with events' do
      let_it_be(:epic) { create(:epic, group: group) }
      let_it_be(:work_item) { epic.work_item }
      let_it_be(:epic_event) { create(:event, :created, group: group, project: nil, target: epic) }

      let_it_be(:epic_work_item_event1) do
        create(:event, :closed, group: group, project: nil, target_id: work_item.id, target_type: 'WorkItem')
      end

      let_it_be(:epic_work_item_event2) do
        create(:event, :reopened, group: group, project: nil, target_id: work_item.id, target_type: 'Issue')
      end

      context 'when events are fetched from the epic and epic work item' do
        it 'returns epic and epic work item events' do
          expect(epic.reload.events).to match_array([epic_event, epic_work_item_event1, epic_work_item_event2])
          expect(work_item.reload.events).to match_array([epic_event, epic_work_item_event1, epic_work_item_event2])

          expect(epic.reload.own_events).to match_array([epic_event])
          expect(work_item.reload.own_events).to match_array([epic_work_item_event1, epic_work_item_event2])
        end
      end
    end
  end

  context 'with subscriptions' do
    let_it_be(:epic) { create(:epic, group: group) }
    let_it_be(:work_item) { epic.work_item }
    let_it_be(:work_item_subscription) { create(:subscription, user: user, subscribable: work_item, subscribed: true) }

    context 'when subscriptions are read from the epic and the epic work item' do
      it 'returns subscriptions from both' do
        expect(epic.reload.subscriptions).to contain_exactly(work_item_subscription)
        expect(work_item.reload.subscriptions).to contain_exactly(work_item_subscription)
      end
    end
  end
end
