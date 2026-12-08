# frozen_string_literal: true

module EE
  module Projects
    module ParticipantsService
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize

      private

      override :project_members_relation
      def project_members_relation
        scope = ::Ai::Catalog::ItemConsumer.without_service_accounts_hidden_from_user_lists(super, project)

        if ::Gitlab::Duo::CodeReview.enabled?(user: current_user, container: project)
          duo_code_review_bot = ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot
          scope = scope.union_with_user(duo_code_review_bot)
        end

        scope
      end
      strong_memoize_attr :project_members_relation
    end
  end
end
