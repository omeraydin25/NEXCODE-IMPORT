# frozen_string_literal: true

module Ci
  # The purpose of this class is to store data of who/what cancelled pipeline.
  # It tracks who cancelled the build and when, along with the reason for cancellation.
  class JobIntervention < Ci::ApplicationRecord
    include Ci::Partitionable

    self.table_name = :p_ci_job_interventions
    self.primary_key = :job_id

    query_constraints :job_id, :partition_id
    partitionable scope: :build, partitioned: true

    belongs_to :build,
      ->(intervention) { in_partition(intervention) },
      class_name: 'Ci::Build',
      foreign_key: :job_id,
      partition_foreign_key: :partition_id,
      inverse_of: :intervention,
      optional: true

    belongs_to :user, optional: true, inverse_of: false
    belongs_to :erased_by, class_name: 'User', optional: true, inverse_of: false
    belongs_to :auto_canceled_by, # rubocop:disable Rails/InverseOf -- no inverse association exists on Ci::Pipeline for job interventions
      ->(intervention) { in_partition(intervention, partition_foreign_key: :auto_canceled_by_partition_id) },
      class_name: 'Ci::Pipeline',
      foreign_key: :auto_canceled_by_id,
      partition_foreign_key: :auto_canceled_by_partition_id,
      optional: true

    enum :cancellation_reason, {
      user_canceled: 0,
      auto_canceled: 1,
      timeout: 2,
      pipeline_canceled: 3,
      force_canceled: 4
    }

    validates :job_id, :partition_id, :project_id, presence: true

    UNIQUE_BY = %i[job_id partition_id].freeze

    def self.record_cancellation(build:, user:, force: false)
      attributes = {
        job_id: build.id,
        partition_id: build.partition_id,
        project_id: build.project_id,
        user_id: user&.id,
        canceled_at: Time.current,
        auto_canceled_by_id: build.auto_canceled_by_id,
        auto_canceled_by_partition_id: build.auto_canceled_by_partition_id,
        cancellation_reason: cancellation_reasons.fetch(determine_reason(build, force).to_s)
      }

      if force
        upsert(attributes, unique_by: UNIQUE_BY, update_only: %i[user_id cancellation_reason])
      else
        insert(attributes, unique_by: UNIQUE_BY)
      end
    end

    def self.record_erase(build:, user:, erased_at:)
      upsert(
        {
          job_id: build.id,
          partition_id: build.partition_id,
          project_id: build.project_id,
          erased_by_id: user&.id,
          erased_at: erased_at
        },
        unique_by: UNIQUE_BY,
        update_only: %i[erased_by_id erased_at]
      )
    end

    def self.determine_reason(build, force)
      return :force_canceled if force
      return :auto_canceled if build.auto_canceled_by_id.present?

      :user_canceled
    end
  end
end
