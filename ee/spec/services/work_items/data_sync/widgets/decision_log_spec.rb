# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::DataSync::Widgets::DecisionLog, feature_category: :team_planning do
  let_it_be(:current_user) { create(:user) }
  let_it_be(:project) { create(:project) }
  let_it_be(:target_project) { create(:project) }
  let_it_be(:work_item) { create(:work_item, project: project) }
  let_it_be(:target_work_item) { create(:work_item, project: target_project) }

  let_it_be(:thread_note) { create(:note, noteable: work_item, project: project) }
  let_it_be(:foreign_note) { create(:note, noteable: create(:work_item, project: project), project: project) }

  let_it_be(:open_decision) do
    create(:work_item_decision, work_item: work_item, title: 'Open', discussion_id: thread_note.discussion_id,
      created_at: 3.days.ago, updated_at: 2.days.ago).tap do |decision|
      create(:work_item_decision_option, :recommended, decision: decision, content: 'Open A')
      create(:work_item_decision_option, decision: decision, content: 'Open B')
    end
  end

  let_it_be(:resolved_decision) do
    create(:work_item_decision, :resolved, work_item: work_item, title: 'Resolved', resolving_note: thread_note,
      discussion_id: thread_note.discussion_id, resolved_at: 1.day.ago).tap do |decision|
      create(:work_item_decision_option, :selected, decision: decision, content: 'Resolved A')
    end
  end

  let_it_be(:resolved_at_create_decision) do
    time = 4.days.ago
    create(:work_item_decision, :resolved, work_item: work_item, title: 'At create', created_at: time,
      resolved_at: time, discussion_id: foreign_note.discussion_id,
      description_version: create(:description_version, issue: work_item))
  end

  let_it_be(:archived_decision) do
    create(:work_item_decision, :archived, work_item: work_item, title: 'Archived').tap do |decision|
      create(:work_item_decision_option, :selected, decision: decision, content: 'Archived A')
      decision.update_columns(author_id: nil, resolved_by_id: nil)
    end
  end

  let_it_be(:recorded_note) do
    SystemNotes::DecisionsService.new(noteable: work_item, container: project, author: current_user)
      .decision_recorded(resolved_decision)
  end

  let(:copied_notes) { {} }

  def run_callbacks(operation:, with_notes: true, source: work_item)
    params = { operation: operation, copied_notes: copied_notes }

    if with_notes
      WorkItems::DataSync::Widgets::Notes.new(
        work_item: source, target_work_item: target_work_item, current_user: current_user,
        params: params.merge(clone_with_notes: true)
      ).after_create
    end

    described_class.new(
      work_item: source, target_work_item: target_work_item, current_user: current_user, params: params
    ).after_save_commit
  end

  def copy_of(decision)
    target_work_item.decisions.find_by(title: decision.title)
  end

  def copied_note_for(note)
    target_work_item.notes.find_by(id: copied_notes[:note_ids][note.id])
  end

  describe '#after_save_commit' do
    context 'when moving' do
      it 'copies every decision with its options, state and timestamps', :aggregate_failures do
        run_callbacks(operation: :move)

        sources = [open_decision, resolved_decision, resolved_at_create_decision, archived_decision]

        expect(target_work_item.decisions.count).to eq(sources.size)

        sources.each do |source|
          copy = copy_of(source)
          persisted = WorkItems::Decision.find(source.id)

          expect(copy.id).not_to eq(source.id)
          expect(copy).to have_attributes(
            work_item_id: target_work_item.id,
            namespace_id: target_work_item.namespace_id,
            state: persisted.state,
            created_at: persisted.created_at,
            updated_at: persisted.updated_at,
            resolved_at: persisted.resolved_at,
            archived_at: persisted.archived_at,
            author_id: persisted.author_id,
            resolved_by_id: persisted.resolved_by_id
          )
          expect(copy.options.map { |option| option.slice(:content, :recommended, :selected) })
            .to eq(source.options.map { |option| option.slice(:content, :recommended, :selected) })
          expect(copy.options.map(&:namespace_id)).to all(eq(target_work_item.namespace_id))
        end
      end

      it 'keeps the decisions in the same id order' do
        run_callbacks(operation: :move)

        expect(target_work_item.decisions.order(:id).map(&:title))
          .to eq(work_item.decisions.order(:id).map(&:title))
      end

      it 'remaps the resolving note and discussion to the copied notes', :aggregate_failures do
        run_callbacks(operation: :move)

        copied_thread_note = copied_note_for(thread_note)

        expect(copy_of(resolved_decision)).to have_attributes(
          resolving_note_id: copied_thread_note.id,
          discussion_id: copied_thread_note.discussion_id
        )
        expect(copy_of(open_decision).discussion_id).to eq(copied_thread_note.discussion_id)
      end

      it 'keeps a discussion from another work item' do
        run_callbacks(operation: :move)

        expect(copy_of(resolved_at_create_decision).discussion_id).to eq(foreign_note.discussion_id)
      end

      it 'clears the description version' do
        run_callbacks(operation: :move)

        expect(copy_of(resolved_at_create_decision).description_version_id).to be_nil
      end

      it 'copies a missing author and resolver' do
        run_callbacks(operation: :move)

        expect(copy_of(archived_decision)).to have_attributes(author_id: nil, resolved_by_id: nil)
      end

      it 'points the copied recorded-decision note at the copied decision', :aggregate_failures do
        run_callbacks(operation: :move)

        note = copied_note_for(recorded_note)
        new_url = Gitlab::UrlBuilder.build(copy_of(resolved_decision))
        label = recorded_note.note[/\[(.*)\]/, 1]

        expect(note.note).to eq("recorded a decision [#{label}](#{new_url})")
        expect(note.note_html).to include(%(href="#{new_url}"))
        expect(note.updated_at).to eq(Note.find(recorded_note.id).updated_at)
      end

      it 'leaves a recorded-decision note for a decision the source does not own unchanged' do
        other_decision = create(:work_item_decision, :resolved, work_item: create(:work_item, project: project))
        leftover_note = SystemNotes::DecisionsService.new(noteable: work_item, container: project, author: current_user)
          .decision_recorded(other_decision)

        run_callbacks(operation: :move)

        expect(copied_note_for(leftover_note).note).to eq(leftover_note.note)
      end

      it 'runs the same number of queries regardless of the number of decisions' do
        create_source = ->(count) do
          create(:work_item, project: project).tap do |source|
            create_list(:work_item_decision, count, work_item: source).each do |decision|
              create_list(:work_item_decision_option, 2, decision: decision)
            end
          end
        end

        two_decisions = create_source.call(2)
        four_decisions = create_source.call(4)

        control = ActiveRecord::QueryRecorder.new do
          run_callbacks(operation: :move, with_notes: false, source: two_decisions)
        end

        expect { run_callbacks(operation: :move, with_notes: false, source: four_decisions) }
          .not_to exceed_query_limit(control)
      end

      context 'with a small batch size' do
        before do
          stub_const("#{described_class}::BATCH_SIZE", 3)
        end

        it 'attaches options to the right decision across batches' do
          run_callbacks(operation: :move)

          [open_decision, resolved_decision, archived_decision].each do |source|
            expect(copy_of(source).options.map(&:content)).to eq(source.options.map(&:content))
          end
        end
      end

      context 'when inserting the options fails' do
        before do
          allow(WorkItems::DecisionOption).to receive(:insert_all).and_raise(ActiveRecord::StatementInvalid)
        end

        it 'copies no decisions' do
          expect { run_callbacks(operation: :move) }.to raise_error(ActiveRecord::StatementInvalid)

          expect(target_work_item.decisions).to be_empty
        end
      end

      context 'when the target has no decision log widget' do
        before do
          stub_feature_flags(decision_log: false)
        end

        it 'still copies the decisions', :aggregate_failures do
          expect(target_work_item.get_widget(:decision_log)).to be_nil

          run_callbacks(operation: :move)

          expect(target_work_item.decisions.count).to eq(4)
        end
      end
    end

    context 'when cloning with notes' do
      it 'remaps the links and leaves the source decisions untouched', :aggregate_failures do
        expect { run_callbacks(operation: :clone) }.not_to change { work_item.decisions.reload.map(&:attributes) }

        copied_thread_note = copied_note_for(thread_note)

        expect(copy_of(resolved_decision)).to have_attributes(
          resolving_note_id: copied_thread_note.id,
          discussion_id: copied_thread_note.discussion_id
        )
      end
    end

    context 'when cloning without notes' do
      it 'keeps the discussion and clears the resolving note', :aggregate_failures do
        run_callbacks(operation: :clone, with_notes: false)

        expect(copy_of(resolved_decision)).to have_attributes(
          resolving_note_id: nil,
          discussion_id: thread_note.discussion_id
        )
      end
    end

    context 'when promoting' do
      it 'copies nothing' do
        expect { run_callbacks(operation: :promote) }.not_to change { WorkItems::Decision.count }
      end
    end

    context 'when the source has notes but no decisions' do
      it 'does not look up the recorded-decision notes', :aggregate_failures do
        source = create(:work_item, project: project)
        create(:note, noteable: source, project: project)

        expect(::Note).not_to receive(:decision_recorded)

        expect { run_callbacks(operation: :move, source: source) }.not_to change { WorkItems::Decision.count }
        expect(copied_notes[:note_ids]).not_to be_empty
      end
    end
  end
end
