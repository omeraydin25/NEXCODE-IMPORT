# frozen_string_literal: true

module Resolvers
  module ArtifactRegistry
    class TrialResolver < BaseResolver
      type ::Types::ArtifactRegistry::TrialType, null: true

      private

      def resolve_artifact_registry(**_args)
        return unless ::Feature.enabled?(:artifact_registry_trial, artifact_registry_organization)

        result = ::ArtifactRegistry::Trial.new(artifact_registry_organization).status
        return if result.reason == :unavailable

        ::Types::ArtifactRegistry::TrialType::Adapter.new(
          status: result.payload[:status],
          organization: artifact_registry_organization,
          anchor_reason: result.reason
        )
      end
    end
  end
end
