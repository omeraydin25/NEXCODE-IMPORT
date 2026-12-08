# frozen_string_literal: true

module Sbom
  class GraphPath < ::SecApplicationRecord
    include BulkInsertSafe

    EDGE_ATTRIBUTES = %i[ancestor_id descendant_id path_length top_level_ancestor].freeze

    belongs_to :ancestor, class_name: 'Sbom::Occurrence', optional: false
    belongs_to :descendant, class_name: 'Sbom::Occurrence', optional: false
    belongs_to :project, class_name: 'Project'

    validates :path_length, presence: true

    scope :by_projects, ->(values) { where(project_id: values) }
    scope :older_than, ->(timestamp) { where(created_at: ...timestamp) }
    scope :by_path_length, ->(path_length) { where(path_length: path_length) }
    scope :by_project_and_timestamp, ->(project_id, created_at) {
      by_projects(project_id).by_path_length(1).where(created_at: created_at)
    }

    def self.latest_graph_timestamp(project_id)
      by_projects(project_id).maximum(:created_at)
    end

    # @return [Array<Array>, nil] the edges of every row at created_at, of any path length,
    #   or nil without reading the rows when the row count differs from expected_count
    def self.graph_edges(project_id, created_at, expected_count:)
      graph = by_projects(project_id).where(created_at: created_at)
      return unless graph.count == expected_count

      # rubocop:disable Database/AvoidUsingPluckWithoutLimit -- the full graph is needed to compare it with a new build
      graph.pluck(*EDGE_ATTRIBUTES)
      # rubocop:enable Database/AvoidUsingPluckWithoutLimit
    end
  end
end
