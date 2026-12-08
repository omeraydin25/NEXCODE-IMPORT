# frozen_string_literal: true

module Ml
  class CandidateMetric < ApplicationRecord
    include LooseIndexScan

    validates :candidate, presence: true
    validates :name, length: { maximum: 250 }, presence: true

    belongs_to :candidate, class_name: 'Ml::Candidate'
    belongs_to :project

    scope :with_name, ->(name) { where(name: name) }
    scope :for_candidates, ->(candidates) { where(candidate_id: candidates.select(:id)) }
    scope :latest, -> { select('DISTINCT ON (candidate_id, name) *').order('candidate_id, name, id DESC') }
    scope :for_history, ->(candidate_id, metric_name) {
      where(candidate_id: candidate_id, name: metric_name)
        .order(step: :asc, tracked_at: :asc)
    }

    # OFFSET 0 keeps the candidate_id index: with ORDER BY id alone, PostgreSQL can scan the whole primary key.
    scope :most_recent_for_candidate, ->(candidate_id, limit) {
      from(where(candidate_id: candidate_id).offset(0), :ml_candidate_metrics)
        .order(id: :desc)
        .limit(limit)
    }

    # @return [ActiveRecord::Relation] the newest row of each metric name, for `limit` names after `after_name`
    def self.latest_by_name(candidate_id, limit:, after_name: nil)
      candidate_metrics = where(candidate_id: candidate_id)
      names = after_name ? candidate_metrics.where(arel_table[:name].gt(after_name)) : candidate_metrics
      names = names.loose_index_scan(column: :name).limit(limit)
      latest = candidate_metrics.where('ml_candidate_metrics.name = names.name').order(id: :desc).limit(1)

      from("(#{names.to_sql}) names CROSS JOIN LATERAL (#{latest.to_sql}) ml_candidate_metrics")
        .order(:name).preload(:project)
    end

    # @return [ActiveRecord::Relation] the newest `limit` rows of each metric name, by name and newest first
    def self.recent_for_names(candidate_id, names, limit:)
      recent = where(candidate_id: candidate_id).where('ml_candidate_metrics.name = names.name')
        .order(id: :desc).limit(limit)
      unnest = sanitize_sql_array(['unnest(ARRAY[?]::text[]) names(name)', names.uniq])

      from("#{unnest} CROSS JOIN LATERAL (#{recent.to_sql}) ml_candidate_metrics").order(:name, id: :desc)
    end
  end
end
