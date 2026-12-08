# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        class CountCustomSecurityAttributesMetric < DatabaseMetric
          operation :count

          relation do
            ::Security::Attribute.not_deleted.by_template_type(nil)
          end
        end
      end
    end
  end
end
