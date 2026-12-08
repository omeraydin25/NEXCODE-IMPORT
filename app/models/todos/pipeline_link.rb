# frozen_string_literal: true

module Todos
  # The pipeline whose failed job raised a build_failed to-do item. The todos
  # table cannot take new columns, so the link lives beside it. The pipeline
  # is in the CI database and projects carries too many foreign keys already,
  # so both are loose foreign keys that remove the row when the parent goes.
  # pipeline_id is a plain value: readers resolve it through
  # Gitlab::Ci::Pipeline::BulkByIdLookup, not an association into Ci.
  class PipelineLink < ApplicationRecord
    self.table_name = 'todo_pipeline_links'
    self.primary_key = :todo_id

    belongs_to :todo, inverse_of: :pipeline_link, optional: false
    belongs_to :project, optional: false

    validates :pipeline_id, presence: true
  end
end
