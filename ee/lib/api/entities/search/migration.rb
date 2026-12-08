# frozen_string_literal: true

module API
  module Entities
    module Search
      class Migration < Grape::Entity # rubocop:disable Search/NamespacedClass
        expose :version, documentation: { type: 'Integer', example: 20230427555555, desc: 'Version of the migration.' }
        expose :name, documentation: {
          type: 'String', example: 'BackfillHiddenOnMergeRequests',
          desc: 'Name of the migration.'
        }

        # rubocop:disable Style/SymbolProc
        expose :started_at, documentation: {
          type: 'DateTime', example: '2023-05-14T12:30:50.355Z',
          desc: 'Start date for the migration.'
        } do |migration|
          migration.started_at
        end

        expose :completed_at, documentation: {
          type: 'DateTime', example: '2023-05-16T12:30:50.355Z',
          desc: 'Completion date for the migration.'
        } do |migration|
          migration.completed_at
        end

        expose :completed, documentation: {
          type: 'Boolean', example: true,
          desc: 'If `true`, the migration is completed.'
        } do |migration|
          migration.load_completed_from_index
        end

        expose :obsolete, documentation: {
          type: 'Boolean', example: false,
          desc: 'If `true`, the migration has been marked as obsolete.'
        } do |migration|
          migration.obsolete?
        end

        expose :migration_state, documentation: {
          type: 'Hash', example: { "task_id" => "task_id" }, desc: 'Stored migration state.'
        } do |migration|
          migration.migration_state
        end
        # rubocop:enable Style/SymbolProc
      end
    end
  end
end
