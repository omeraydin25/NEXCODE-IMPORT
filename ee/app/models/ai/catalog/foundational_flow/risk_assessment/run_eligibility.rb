# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module RiskAssessment
        # Skips a triggered run when no criteria file defines an area that the merge request changes.
        module RunEligibility
          module_function

          def call(project:, resource:)
            return true if Context.areas_for(resource).any?

            ::Gitlab::AppJsonLogger.info(
              message: 'Skipping risk assessment flow: no area applies to the merge request',
              ::Labkit::Fields::GL_PROJECT_ID => project.id,
              merge_request_id: resource.id
            )

            false
          end
        end
      end
    end
  end
end
