# frozen_string_literal: true

module ArtifactRegistry
  # Shared reads for the Artifact Registry fields that hang off the registry type.
  module ResolvesOnRegistry
    extend ActiveSupport::Concern

    # @note An unresolved registry carries no slug, and the client's blank-slug guard would raise.
    def resolve(**args)
      return unless presented_registry.resolved?

      super
    end

    private

    # @note `Resolvers::BaseResolver#object` unwraps the presenter to its value object, so reads go through
    #   `@object`, where the organization stays reachable.
    # @return [ArtifactRegistry::RegistryPresenter]
    def presented_registry
      @object
    end

    # @return [Organizations::Organization]
    def artifact_registry_organization
      presented_registry.organization
    end
  end
end
