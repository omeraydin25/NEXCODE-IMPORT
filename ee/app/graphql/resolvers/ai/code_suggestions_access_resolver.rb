# frozen_string_literal: true

module Resolvers
  module Ai
    class CodeSuggestionsAccessResolver < BaseResolver
      type ::GraphQL::Types::Boolean, null: false

      def resolve
        return false unless current_user

        Feature.enabled?(:ai_duo_code_suggestions_switch, :instance, type: :ops) &&
          Ability.allowed?(current_user, :access_code_suggestions) &&
          !::Ai::UserAuthorizer.for(current_user).code_suggestions_turned_off_by_all_namespaces?
      end
    end
  end
end
