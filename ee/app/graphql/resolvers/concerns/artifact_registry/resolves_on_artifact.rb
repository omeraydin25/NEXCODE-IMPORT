# frozen_string_literal: true

module ArtifactRegistry
  # Shared reads for the Artifact Registry fields that hang off an artifact element: a package or an image.
  module ResolvesOnArtifact
    extend ActiveSupport::Concern

    private

    # @note `Resolvers::BaseResolver#object` unwraps the presenter to its value object, so reads go through
    #   `@object`, where the repository and organization stay reachable.
    # @return [ArtifactRegistry::ArtifactPresenter]
    def presented_artifact
      @object
    end

    # @return [ArtifactRegistry::RepositoryPresenter]
    def presented_repository
      presented_artifact.repository
    end

    # @return [Organizations::Organization]
    def artifact_registry_organization
      presented_artifact.organization
    end
  end
end
