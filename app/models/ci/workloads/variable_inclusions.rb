# frozen_string_literal: true

module Ci
  module Workloads
    class VariableInclusions < Ci::ApplicationRecord
      include Ci::Partitionable

      self.table_name = :p_ci_workload_variable_inclusions
      self.primary_key = :id

      belongs_to :project
      belongs_to :workload,
        class_name: 'Ci::Workloads::Workload',
        foreign_key: [:workload_id, :partition_id],
        primary_key: [:id, :partition_id],
        inverse_of: :variable_inclusions
      partitionable partitioned: true
      validates :project, presence: true
      validates :variable_name, presence: true, length: { maximum: 255 }
    end
  end
end
