# frozen_string_literal: true

module Gitlab
  module Duo
    module SuggestedReviewers
      module_function

      def available?(project)
        ::Gitlab::SafeRequestStore.fetch([:suggested_reviewers_available, project.id]) do
          ::Feature.disabled?(:hide_suggested_reviewers, project, type: :beta) &&
            ::Gitlab.com? && # rubocop:todo Gitlab/AvoidGitlabInstanceChecks -- Should be resolved in future
            project.licensed_feature_available?(:suggested_reviewers)
        end
      end

      def enabled?(project)
        available?(project) && project.suggested_reviewers_enabled
      end
    end
  end
end
