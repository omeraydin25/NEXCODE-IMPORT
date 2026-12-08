# frozen_string_literal: true

module EE
  module Autocomplete # rubocop:disable Gitlab/BoundedContexts -- FOSS finder is not bounded to a context
    module UsersFinder
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize

      private

      override :find_users
      def find_users
        namespace = project || group
        return super unless namespace

        ::Ai::Catalog::ItemConsumer.without_service_accounts_hidden_from_user_lists(super, namespace)
      end

      override :project_users
      def project_users
        users = super

        if ::Gitlab::Duo::CodeReview.enabled?(user: current_user, container: project)
          duo_code_review_bot = ::Users::Internal.in_organization(project.organization_id).duo_code_review_bot
          users = users.union_with_user(duo_code_review_bot)
        end

        users
      end
    end
  end
end
