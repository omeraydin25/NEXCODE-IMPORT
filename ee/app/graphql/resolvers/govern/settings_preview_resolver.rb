# frozen_string_literal: true

module Resolvers
  module Govern
    class SettingsPreviewResolver < BaseResolver
      type ::Types::Govern::SettingsPreviewType, null: true

      authorize :update_project
      authorizes_object!

      authorize_granular_token permissions: :read_govern_policy, boundary: :itself, boundary_type: :project

      def resolve
        service = ::Govern::PolicyEngine::PreviewService.new(project: object, current_user: current_user)

        service.execute if service.enabled?
      end
    end
  end
end
