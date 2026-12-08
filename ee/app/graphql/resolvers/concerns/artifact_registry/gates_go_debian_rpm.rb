# frozen_string_literal: true

module ArtifactRegistry
  # Adds the `artifact_registry_go_debian_rpm` flag to AcquiresClient's `artifact_registry_ui` check.
  # Include it in a class that already includes AcquiresClient, so `super` reaches that check.
  module GatesGoDebianRpm
    extend ActiveSupport::Concern

    private

    def artifact_registry_enabled?
      super && ::Feature.enabled?(:artifact_registry_go_debian_rpm, artifact_registry_organization)
    end
  end
end
