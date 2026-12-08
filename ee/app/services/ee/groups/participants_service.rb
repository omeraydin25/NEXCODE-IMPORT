# frozen_string_literal: true

module EE
  module Groups # rubocop:disable Gitlab/BoundedContexts -- EE extension of CE Groups::ParticipantsService
    module ParticipantsService
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize

      private

      override :group_members_relation
      def group_members_relation
        members = super
        return unless members

        ::Ai::Catalog::ItemConsumer.without_service_accounts_hidden_from_user_lists(members, group)
      end
      strong_memoize_attr :group_members_relation
    end
  end
end
