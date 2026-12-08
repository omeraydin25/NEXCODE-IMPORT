# frozen_string_literal: true

module EE
  module RapidDiffs
    module MergeRequestPresenter
      extend ::Gitlab::Utils::Override

      override :user_permissions
      def user_permissions
        super.merge(
          can_resolve_discussions_with_ai: resource.can_resolve_discussions_with_ai?(current_user)
        )
      end
    end
  end
end
