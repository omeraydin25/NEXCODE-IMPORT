# frozen_string_literal: true

module Resolvers
  module Ai
    class DuoDefaultNamespaceCandidatesResolver < BaseResolver
      include Gitlab::Graphql::Authorize::AuthorizeResource

      type Types::NamespaceType.connection_type, null: true

      before_connection_authorization do |nodes, current_user|
        # The preloader runs up to 7 queries and saves 3 for each group, so it pays off from 3 groups.
        ::Preloaders::GroupPolicyPreloader.new(nodes, current_user).execute if nodes.size > 2
      end

      def resolve
        return Namespace.none unless current_user

        current_user.user_preference.duo_default_namespace_candidates
      end
    end
  end
end
