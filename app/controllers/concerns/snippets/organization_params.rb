# frozen_string_literal: true

module Snippets
  module OrganizationParams
    extend ActiveSupport::Concern

    private

    # @note Uses only a snippet the user can read, so others can't learn a private snippet's Organization.
    def organization_params
      return super unless request.path_parameters.key?(:snippet_id) || request.path_parameters.key?(:id)
      return super unless snippet && can?(current_user, :read_snippet, snippet)

      super.merge(snippet_id: snippet.id)
    end
  end
end
