# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        class CountProjectsWithSecurityAttributesMetric < DatabaseMetric
          operation :distinct_count, column: :project_id

          relation do
            ::Security::ProjectToSecurityAttribute
          end
        end
      end
    end
  end
end
