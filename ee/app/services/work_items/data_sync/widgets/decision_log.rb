# frozen_string_literal: true

module WorkItems
  module DataSync
    module Widgets
      class DecisionLog < Base
        RECORDED_DECISION_LINK = /\]\([^)]*#decision_(\d+)\)\z/

        def after_save_commit
          return if params[:operation] == :promote

          ::ApplicationRecord.transaction do
            decision_ids_map = copy_decisions
            rewrite_recorded_decision_links(decision_ids_map)
          end
        end

        def post_move_cleanup
          work_item.decisions.each_batch(of: BATCH_SIZE) do |batch|
            # Options are removed via the DB-level ON DELETE CASCADE
            batch.delete_all
          end
        end

        private

        def copy_decisions
          decision_ids_map = {}

          work_item.decisions.each_batch(of: BATCH_SIZE) do |batch|
            decisions = batch.preload_options.sort_by(&:id)
            batch_ids_map = decisions.map(&:id).zip(allocate_decision_ids(decisions.size).sort).to_h

            ::WorkItems::Decision.insert_all(
              decisions.map { |decision| new_decision_attributes(decision, batch_ids_map[decision.id]) }
            )
            copy_options(decisions.flat_map(&:options), batch_ids_map)

            decision_ids_map.merge!(batch_ids_map)
          end

          decision_ids_map
        end

        def allocate_decision_ids(count)
          sequence = ActiveRecord::Relation::QueryAttribute.new(
            'sequence', ::WorkItems::Decision.sequence_name, ActiveRecord::Type::Value.new
          )
          size = ActiveRecord::Relation::QueryAttribute.new('size', count, ActiveRecord::Type::Value.new)

          ::WorkItems::Decision.connection.select_values(
            'SELECT NEXTVAL($1) FROM GENERATE_SERIES(1, $2)',
            'allocate_decision_ids',
            [sequence, size]
          )
        end

        def new_decision_attributes(decision, new_id)
          decision.attributes.merge(
            'id' => new_id,
            'work_item_id' => target_work_item.id,
            'namespace_id' => target_work_item.namespace_id,
            'resolving_note_id' => copied_note_ids[decision.resolving_note_id],
            'discussion_id' => copied_discussion_ids.fetch(decision.discussion_id, decision.discussion_id),
            'description_version_id' => nil
          )
        end

        def copy_options(options, decision_ids_map)
          return if options.empty?

          ::WorkItems::DecisionOption.insert_all(
            options.map do |option|
              option.attributes.except('id').merge(
                'work_item_decision_id' => decision_ids_map[option.work_item_decision_id],
                'namespace_id' => target_work_item.namespace_id
              )
            end
          )
        end

        def rewrite_recorded_decision_links(decision_ids_map)
          return if decision_ids_map.empty?

          target_work_item.notes.system.decision_recorded.each do |note|
            rewrite_recorded_decision_link(note, decision_ids_map)
          end
        end

        def rewrite_recorded_decision_link(note, decision_ids_map)
          old_id = note.note[RECORDED_DECISION_LINK, 1].to_i
          new_id = decision_ids_map[old_id]
          return unless new_id

          note.note = note.note.sub(RECORDED_DECISION_LINK) { "](#{recorded_decision_url(new_id)})" }
          note.update_columns(note.refresh_markdown_cache.merge('note' => note.note))
        end

        def recorded_decision_url(decision_id)
          ::Gitlab::UrlBuilder.build(::WorkItems::Decision.new(id: decision_id, work_item: target_work_item))
        end

        def copied_note_ids
          copied_notes.fetch(:note_ids, {})
        end

        def copied_discussion_ids
          copied_notes.fetch(:discussion_ids, {})
        end
      end
    end
  end
end
