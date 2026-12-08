# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Epic, feature_category: :portfolio_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from epic_spec.rb by topic
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }

  describe 'validations' do
    subject { build(:epic) }

    it { is_expected.to validate_presence_of(:group) }
    it { is_expected.to validate_presence_of(:author) }
    it { is_expected.to validate_presence_of(:title) }
    it { is_expected.to validate_presence_of(:work_item) }

    context 'when parent is set' do
      subject { build(:epic, parent: build(:epic)) }

      it { is_expected.to validate_presence_of(:work_item_parent_link) }

      context 'when epic parent is not the same as the work item parent' do
        let_it_be(:parent_epic) { create(:epic) }
        let_it_be(:other_epic) { create(:epic) }
        let_it_be(:child_epic, freeze: false) { build(:epic, parent: parent_epic) }

        before do
          child_epic.work_item_parent_link.work_item_parent = other_epic.work_item
        end

        it 'errors' do
          expect(::Gitlab::EpicWorkItemSync::Logger).to receive(:error).with({
            message: 'Work item epic parent mismatch',
            work_item_parent_link_id: child_epic.work_item_parent_link.id,
            epic_parent_id: parent_epic.id
          })

          expect(child_epic.save).to be(false)
          expect(child_epic.errors[:parent]).to include("Epic and its work item parent must be the same")
        end
      end
    end

    context 'when parent is not set' do
      it { is_expected.not_to validate_presence_of(:work_item_parent_link) }
    end

    it { is_expected.to validate_presence_of(:total_opened_issue_weight) }
    it { is_expected.to validate_presence_of(:total_closed_issue_weight) }
    it { is_expected.to validate_presence_of(:total_opened_issue_count) }
    it { is_expected.to validate_presence_of(:total_closed_issue_count) }

    it { is_expected.to validate_numericality_of(:total_opened_issue_weight).only_integer }
    it { is_expected.to validate_numericality_of(:total_closed_issue_weight).only_integer }
    it { is_expected.to validate_numericality_of(:total_opened_issue_count).only_integer }
    it { is_expected.to validate_numericality_of(:total_closed_issue_count).only_integer }

    it 'is valid with a valid parent' do
      epic = build(:epic, group: group, parent: create(:epic, group: group))

      expect(epic).to be_valid
    end

    it 'is valid if epic is confidential and has only confidential issues' do
      epic = create(:epic, :confidential, group: group)
      create(:issue, :confidential, project: project, epic: epic)

      expect(epic).to be_valid
    end

    it 'is not valid if epic is confidential and has non-confidential issues' do
      epic = create(:epic, group: group)
      create(:issue, project: project, epic: epic)

      epic.confidential = true

      expect(epic).not_to be_valid
    end

    it 'is valid if epic is confidential and has only confidential subepics' do
      epic = create(:epic, group: group)
      create(:epic, :confidential, parent: epic, group: group)

      epic.confidential = true

      expect(epic).to be_valid
    end

    it 'is not valid if epic is confidential and has non-confidential subepics' do
      epic = create(:epic, group: group)
      create(:epic, parent: epic, group: group)

      epic.confidential = true

      expect(epic).not_to be_valid
    end

    describe 'children count' do
      let_it_be(:parent_epic) { create(:epic, group: group) }
      let_it_be_with_reload(:child_epic1) { create(:epic, group: group, parent: parent_epic) }
      let_it_be(:child_epic2) { create(:epic, group: group, parent: parent_epic) }
      let_it_be(:child_issue) { create(:issue, project: project, title: "Child") }
      let_it_be(:epic_issue) { create(:epic_issue, epic: parent_epic, issue: child_issue) }

      let(:error) { _('You cannot add any more epics. This epic already has maximum number of child issues & epics.') }

      subject(:epic) { build(:epic, group: group, parent: parent_epic) }

      it { is_expected.to be_valid }

      context 'when child count limit was reached' do
        before do
          stub_const("EE::#{described_class}::MAX_CHILDREN_COUNT", 2)
        end

        it 'is not valid' do
          expect(epic).not_to be_valid
          expect(epic.errors[:parent]).to match_array([error])
        end

        it 'already assigned epics are still valid' do
          expect(child_epic1).to be_valid
        end

        it 'is valid when removing parent' do
          child_epic1.parent = nil

          expect(child_epic1).to be_valid
        end

        it 'is not valid when changing parents' do
          epic_with_other_parent = create(:epic, group: group, parent: create(:epic, group: group))
          expect(epic_with_other_parent).to be_valid

          epic_with_other_parent.work_item_parent_link = build(:parent_link, work_item_parent: parent_epic.work_item, work_item: epic_with_other_parent.work_item)
          epic_with_other_parent.parent = parent_epic

          expect(epic_with_other_parent).not_to be_valid
          expect(epic_with_other_parent.errors[:parent]).to match_array([error])
        end
      end
    end

    describe 'maximum hierarchy depth' do
      let_it_be(:group) { create(:group) }
      let_it_be_with_reload(:level_1) { create(:epic, group: group) }
      let_it_be_with_reload(:level_2) { create(:epic, parent: level_1, group: group) }
      let_it_be_with_reload(:level_3) { create(:epic, parent: level_2, group: group) }

      before do
        stub_const("EE::#{described_class}::MAX_HIERARCHY_DEPTH", 3)
      end

      context 'for a new epic' do
        subject(:create_epic) { build(:epic, group: group, parent: parent) }

        context 'when it below maximum depth' do
          let(:parent) { level_2 }

          it { is_expected.to be_valid }
        end

        context 'when goes above maximum depth' do
          let(:parent) { level_3 }
          let(:expected_error) { 'This epic cannot be added. One or more epics would exceed the maximum depth (3) from its most distant ancestor.' }

          it 'is invalid' do
            epic = create_epic

            expect(epic).to be_invalid
            expect(epic.errors[:parent]).to include(expected_error)
          end
        end
      end
    end

    %i[start_date start_date_fixed due_date due_date_fixed].each do |field|
      context 'for new records' do
        it "validates #{field} minimum value" do
          epic = build(:epic, field => WorkItems::DatesSource::MIN_DATE_LIMIT - 1.day)

          expect(epic).not_to be_valid
          expect(epic.errors[field]).to include('must be greater than or equal to 1000-01-01')
        end

        it "validates #{field} maximum value" do
          epic = build(:epic, field => WorkItems::DatesSource::MAX_DATE_LIMIT + 1.day)

          expect(epic).not_to be_valid
          expect(epic.errors[field]).to include('must be less than or equal to 9999-12-31')
        end
      end

      context 'for existing records' do
        it "validates #{field} only if it was updated", :aggregate_failures do
          epic = build(:epic, field => WorkItems::DatesSource::MAX_DATE_LIMIT + 1.day)
          epic.save!(validate: false)

          expect(epic).to be_valid

          epic[field] += 1.day
          expect(epic).not_to be_valid
          expect(epic.errors[field]).to include('must be less than or equal to 9999-12-31')
        end
      end
    end
  end

  describe '#max_children_count_achieved?' do
    let_it_be(:parent_epic) { create(:epic, group: group) }
    let_it_be(:child_epic1) { create(:epic, group: group, parent: parent_epic) }
    let_it_be(:child_epic2) { create(:epic, group: group, parent: parent_epic) }
    let_it_be(:child_issue1) { create(:issue, project: project, title: "Child") }
    let_it_be(:epic_issue) { create(:epic_issue, epic: parent_epic, issue: child_issue1) }

    before do
      stub_const("EE::#{described_class}::MAX_CHILDREN_COUNT", 4)
    end

    context 'when the epic has fewer than MAX_CHILDREN_COUNT children' do
      it 'returns false' do
        expect(parent_epic.max_children_count_achieved?).to be_falsey
      end
    end

    context 'when the epic has exactly MAX_CHILDREN_COUNT children' do
      it 'returns true' do
        child_issue2 = create(:issue, project: project, title: "Child")
        create(:epic_issue, epic: parent_epic, issue: child_issue2)

        expect(parent_epic.max_children_count_achieved?).to be_truthy
      end
    end
  end

  describe '#confidentiality_errors' do
    let_it_be(:epic) { create(:epic, group: group) }

    it 'returns correct message if epic has non-confidential issues' do
      create(:issue, project: project, epic: epic)

      expect(epic.confidentiality_errors)
        .to contain_exactly('Cannot make the epic confidential if it contains non-confidential issues')
    end

    it 'returns correct message if epic has non-confidential subepics' do
      create(:epic, parent: epic, group: group)

      expect(epic.confidentiality_errors)
        .to contain_exactly('Cannot make the epic confidential if it contains non-confidential child epics')
    end

    it 'is empty if epic has only confidential subepics' do
      create(:epic, :confidential, parent: epic, group: group)

      expect(epic.confidentiality_errors).to be_empty
    end

    it 'is empty if epic has only confidential issues' do
      create(:issue, :confidential, project: project, epic: epic)

      expect(epic.confidentiality_errors).to be_empty
    end
  end
end
