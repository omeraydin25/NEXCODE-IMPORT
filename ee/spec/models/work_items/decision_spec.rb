# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Decision, feature_category: :team_planning do
  describe 'associations' do
    it { is_expected.to belong_to(:work_item).inverse_of(:decisions) }
    it { is_expected.to belong_to(:namespace) }
    it { is_expected.to belong_to(:author).class_name('User') }
    it { is_expected.to belong_to(:resolved_by).class_name('User').optional }
    it { is_expected.to belong_to(:resolving_note).class_name('Note').optional }
    it { is_expected.to belong_to(:workflow).class_name('Ai::DuoWorkflows::Workflow').optional }
    it { is_expected.to belong_to(:description_version).optional }

    it 'has many options' do
      is_expected.to have_many(:options)
        .class_name('WorkItems::DecisionOption')
        .with_foreign_key(:work_item_decision_id)
        .inverse_of(:decision)
    end
  end

  describe 'description version' do
    let_it_be(:work_item) { create(:work_item) }
    let_it_be_with_reload(:decision) { create(:work_item_decision, work_item: work_item) }

    it 'is cleared when the description version is deleted', :aggregate_failures do
      version = create(:description_version, issue: work_item)
      decision.update!(description_version: version)

      version.destroy!

      expect(decision.reload.description_version_id).to be_nil
    end
  end

  describe 'state' do
    let_it_be(:work_item) { create(:work_item) }
    let_it_be(:active_decision) { create(:work_item_decision, work_item: work_item) }
    let_it_be(:resolved_decision) { create(:work_item_decision, :resolved, work_item: work_item) }
    let_it_be(:archived_decision) { create(:work_item_decision, :archived, work_item: work_item) }

    describe 'scopes' do
      it 'partition the decisions by state' do
        expect(described_class.active).to contain_exactly(active_decision)
        expect(described_class.resolved).to contain_exactly(resolved_decision)
        expect(described_class.archived).to contain_exactly(archived_decision)
      end
    end

    describe '.with_state' do
      it 'returns the matching scope' do
        expect(described_class.with_state(:active)).to contain_exactly(active_decision)
        expect(described_class.with_state('resolved')).to contain_exactly(resolved_decision)
        expect(described_class.with_state(:archived)).to contain_exactly(archived_decision)
      end

      it 'returns nothing for an unknown state' do
        expect(described_class.with_state(:unknown)).to be_empty
        expect(described_class.with_state(nil)).to be_empty
      end
    end

    describe '.with_states' do
      it 'unions the matching scopes' do
        expect(described_class.with_states([:active, :archived])).to contain_exactly(active_decision, archived_decision)
        expect(described_class.with_states(%w[resolved])).to contain_exactly(resolved_decision)
      end

      it 'returns nothing for no states or only unknown states' do
        expect(described_class.with_states([])).to be_empty
        expect(described_class.with_states(nil)).to be_empty
        expect(described_class.with_states([:unknown])).to be_empty
      end
    end

    describe '#state' do
      it 'agrees with the scopes' do
        expect(active_decision.state).to eq(:active)
        expect(resolved_decision.state).to eq(:resolved)
        expect(archived_decision.state).to eq(:archived)
      end
    end
  end

  describe '.preload_options' do
    it 'preloads the options' do
      create(:work_item_decision_option)

      decision = described_class.preload_options.last

      expect { decision.options.to_a }.not_to make_queries
    end
  end

  describe 'validations' do
    it { is_expected.to validate_presence_of(:work_item) }
    it { is_expected.to validate_presence_of(:namespace) }
    it { is_expected.to validate_presence_of(:author).on(:create) }
    it { is_expected.to validate_presence_of(:question) }
    it { is_expected.to validate_length_of(:question).is_at_most(described_class::TITLE_LENGTH_MAX) }

    context 'when created as resolved without a title' do
      subject { build(:work_item_decision, :resolved, title: nil) }

      it { is_expected.to be_valid }
    end

    context 'when created as open without a title' do
      subject { build(:work_item_decision, title: nil) }

      it { is_expected.not_to be_valid }
    end

    it 'prevents blanking the title of an open decision on update' do
      decision = create(:work_item_decision)
      decision.title = nil

      expect(decision).not_to be_valid
    end

    it { is_expected.to validate_length_of(:description).is_at_most(described_class::DESCRIPTION_LENGTH_MAX) }

    it 'validates the length of resolution_rationale' do
      is_expected.to validate_length_of(:resolution_rationale)
        .is_at_most(described_class::RESOLUTION_RATIONALE_LENGTH_MAX)
    end

    describe 'source_link' do
      it { is_expected.to validate_length_of(:source_link).is_at_most(described_class::SOURCE_LINK_LENGTH_MAX) }
      it { is_expected.to allow_value(nil).for(:source_link) }
      it { is_expected.to allow_value('https://docs.google.com/document/d/abc123').for(:source_link) }
      it { is_expected.not_to allow_value('not a url').for(:source_link) }
      it { is_expected.not_to allow_value('javascript:alert(1)').for(:source_link) }
    end

    describe 'discussion_id format' do
      it { is_expected.to allow_value(nil).for(:discussion_id) }
      it { is_expected.to allow_value(SecureRandom.hex(20)).for(:discussion_id) }
      it { is_expected.not_to allow_value(SecureRandom.hex(19)).for(:discussion_id) }
      it { is_expected.not_to allow_value(SecureRandom.hex(21)).for(:discussion_id) }
      it { is_expected.not_to allow_value("g#{SecureRandom.hex(20)[1..]}").for(:discussion_id) }
    end

    describe 'resolved_by' do
      it 'is required when resolved_at is set' do
        decision = build(:work_item_decision, resolved_at: Time.current, resolved_by: nil)

        expect(decision).not_to be_valid
        expect(decision.errors[:resolved_by]).to include("can't be blank")
      end

      it 'allows updates after the resolver user was deleted' do
        decision = create(:work_item_decision, :resolved)
        decision.update_column(:resolved_by_id, nil)

        expect(decision.reload.update(title: 'Updated title')).to be(true)
      end

      it 'is not required when resolved_at is nil' do
        decision = build(:work_item_decision, resolved_at: nil, resolved_by: nil)

        expect(decision).to be_valid
      end
    end

    describe 'decisions count limit' do
      let_it_be(:work_item) { create(:work_item) }
      let_it_be_with_refind(:active_decision) { create(:work_item_decision, work_item: work_item) }

      before do
        stub_const('WorkItems::Decision::MAX_DECISIONS_PER_WORK_ITEM', 2)
      end

      it 'allows a new decision below the limit' do
        decision = build(:work_item_decision, work_item: work_item)

        expect(decision).to be_valid
        expect(decision.too_many_decisions?).to be(false)
      end

      context 'when the work item is at the limit' do
        let_it_be(:archived_decision) { create(:work_item_decision, :archived, work_item: work_item) }

        it 'rejects a new decision, counting archived decisions' do
          decision = build(:work_item_decision, work_item: work_item)

          expect(decision).not_to be_valid
          expect(decision.too_many_decisions?).to be(true)
          expect(decision.errors[:base]).to contain_exactly('Work item cannot have more than 2 decisions')
        end

        it 'allows a decision on another work item' do
          expect(build(:work_item_decision)).to be_valid
        end

        it 'allows updating existing decisions' do
          expect(active_decision.update(title: 'Updated title')).to be(true)
        end
      end
    end
  end

  describe '#resolvable_by_note?' do
    let_it_be(:work_item) { create(:work_item) }
    let_it_be(:decision) { create(:work_item_decision, work_item: work_item) }

    it 'accepts a user comment on the same work item' do
      note = create(:note, noteable: work_item, project: work_item.project)

      expect(decision.resolvable_by_note?(note)).to be(true)
    end

    it 'rejects a system note' do
      note = create(:note, :system, noteable: work_item, project: work_item.project)

      expect(decision.resolvable_by_note?(note)).to be(false)
    end

    it 'rejects a note on another noteable' do
      note = create(:note)

      expect(decision.resolvable_by_note?(note)).to be(false)
    end
  end

  describe '#internal_discussion?' do
    let_it_be(:work_item) { create(:work_item) }

    it 'is false without a discussion' do
      decision = build(:work_item_decision, work_item: work_item, discussion_id: nil)

      expect(decision.internal_discussion?).to be(false)
    end

    it 'is false for a public discussion' do
      note = create(:note, noteable: work_item, project: work_item.project)
      decision = build(:work_item_decision, work_item: work_item, discussion_id: note.discussion_id)

      expect(decision.internal_discussion?).to be(false)
    end

    it 'is true for an internal discussion' do
      note = create(:note, :confidential, noteable: work_item, project: work_item.project)
      decision = build(:work_item_decision, work_item: work_item, discussion_id: note.discussion_id)

      expect(decision.internal_discussion?).to be(true)
    end

    it "is true for another work item's internal discussion" do
      note = create(:note, :confidential)
      decision = build(:work_item_decision, work_item: work_item, discussion_id: note.discussion_id)

      expect(decision.internal_discussion?).to be(true)
    end

    it 'is true when the discussion does not exist' do
      decision = build(:work_item_decision, work_item: work_item, discussion_id: 'a' * 40)

      expect(decision.internal_discussion?).to be(true)
    end
  end

  describe '#select_options!' do
    let_it_be(:work_item) { create(:work_item) }
    let_it_be_with_reload(:decision) { create(:work_item_decision, work_item: work_item) }
    let_it_be_with_reload(:chosen_option) do
      create(:work_item_decision_option, decision: decision, content: 'Use PostgreSQL')
    end

    let_it_be_with_reload(:other_option) do
      create(:work_item_decision_option, decision: decision, content: 'Use Redis')
    end

    let_it_be_with_reload(:foreign_option) { create(:work_item_decision_option) }

    subject(:select_options) { decision.select_options!([chosen_option.id, foreign_option.id]) }

    it 'selects only the given options of this decision' do
      select_options

      expect(decision.options.map { |option| option.slice(:content, :selected) }).to match_array([
        { 'content' => 'Use PostgreSQL', 'selected' => true },
        { 'content' => 'Use Redis', 'selected' => false }
      ])
      expect(foreign_option.reload.selected).to be(false)
    end

    it 'does not write unselected options' do
      expect { select_options }.not_to change { other_option.reload.updated_at }
    end

    it 'bumps updated_at on the selected options' do
      expect { select_options }.to change { chosen_option.reload.updated_at }
    end

    it 'selects nothing for empty ids' do
      expect { decision.select_options!([]) }
        .to not_change { decision.options.where(selected: true).count }
        .and not_change { chosen_option.reload.updated_at }
    end

    it 'runs no query for empty ids' do
      decision

      expect { decision.select_options!([]) }.not_to exceed_query_limit(0)
    end

    it 'refreshes already loaded options' do
      decision.options.to_a

      select_options

      expect(decision.options.find { |option| option.id == chosen_option.id }.selected).to be(true)
    end
  end

  describe '#write_in_option!' do
    let_it_be(:work_item) { create(:work_item) }
    let_it_be_with_reload(:decision) { create(:work_item_decision, :resolved, work_item: work_item) }
    let_it_be_with_reload(:selected_option) do
      create(:work_item_decision_option, :selected, decision: decision, content: 'Use PostgreSQL')
    end

    let_it_be_with_reload(:other_option) do
      create(:work_item_decision_option, decision: decision, content: 'Use Redis')
    end

    subject(:written_in_option) { decision.write_in_option!('Use SQLite') }

    it 'deselects the selected options and adds the content as the only selected option' do
      expect { written_in_option }.to change { decision.options.count }.by(1)

      expect(written_in_option).to have_attributes(content: 'Use SQLite', selected: true, decision: decision)
      expect(decision.options.map { |option| option.slice(:content, :selected) }).to match_array([
        { 'content' => 'Use PostgreSQL', 'selected' => false },
        { 'content' => 'Use Redis', 'selected' => false },
        { 'content' => 'Use SQLite', 'selected' => true }
      ])
    end

    it 'does not write unselected options' do
      expect { written_in_option }.not_to change { other_option.reload.updated_at }
    end

    it 'bumps updated_at on the deselected options' do
      expect { written_in_option }.to change { selected_option.reload.updated_at }
    end

    it 'refreshes already loaded options' do
      decision.options.to_a

      written_in_option

      expect(decision.options.map { |option| option.slice(:content, :selected) }).to match_array([
        { 'content' => 'Use PostgreSQL', 'selected' => false },
        { 'content' => 'Use Redis', 'selected' => false },
        { 'content' => 'Use SQLite', 'selected' => true }
      ])
    end

    context 'when the decision is at the options limit' do
      before do
        stub_const('WorkItems::Decision::MAX_OPTIONS_PER_DECISION', 2)
        stub_const('WorkItems::Decision::MAX_OPTIONS_WITH_WRITE_IN', 3)
      end

      it 'adds the option past the limit' do
        expect { written_in_option }.to change { decision.options.count }.from(2).to(3)
      end
    end

    context 'when the decision is already past the options limit' do
      before do
        stub_const('WorkItems::Decision::MAX_OPTIONS_PER_DECISION', 1)
        stub_const('WorkItems::Decision::MAX_OPTIONS_WITH_WRITE_IN', 2)
      end

      it 'raises and leaves the options unchanged' do
        expect { written_in_option }.to raise_error(ActiveRecord::RecordInvalid, /more than 2 options/)

        expect(decision.options.reload.map { |option| option.slice(:content, :selected) }).to match_array([
          { 'content' => 'Use PostgreSQL', 'selected' => true },
          { 'content' => 'Use Redis', 'selected' => false }
        ])
      end
    end
  end

  describe '#set_namespace' do
    it 'copies the namespace from the work item' do
      work_item = create(:work_item)
      decision = build(:work_item_decision, work_item: work_item, namespace: nil)

      expect(decision).to be_valid
      expect(decision.namespace).to eq(work_item.namespace)
    end
  end

  describe 'factory' do
    it 'is valid' do
      expect(build(:work_item_decision)).to be_valid
    end

    it 'is valid with the :resolved trait' do
      expect(build(:work_item_decision, :resolved)).to be_valid
    end

    it 'is valid and resolved with the :archived trait' do
      decision = build(:work_item_decision, :archived)

      expect(decision).to be_valid
      expect(decision.archived_at).to be_present
      expect(decision.resolved_at).to be_present
    end
  end
end
