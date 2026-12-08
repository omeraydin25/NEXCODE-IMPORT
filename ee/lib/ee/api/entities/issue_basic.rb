# frozen_string_literal: true

module EE
  module API
    module Entities
      module IssueBasic
        extend ActiveSupport::Concern

        prepended do
          expose :weight,
            documentation: { type: 'Integer', example: 5, desc: 'Weight of the issue. Premium and Ultimate only.' },
            if: ->(issue, _) { issue.weight_available? }

          expose(:blocking_issues_count,
            documentation: {
              type: 'Integer', example: 2, desc: 'Number of issues the issue is blocking.'
            }) do |issue, options|
            issuable_metadata.blocking_issues_count
          end
        end
      end
    end
  end
end
