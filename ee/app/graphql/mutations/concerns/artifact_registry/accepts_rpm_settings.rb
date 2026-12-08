# frozen_string_literal: true

module ArtifactRegistry
  module AcceptsRpmSettings
    extend ActiveSupport::Concern

    included do
      argument :rpm_settings, ::Types::ArtifactRegistry::RpmSettingsInputType,
        required: false,
        validates: { allow_null: false },
        experiment: { milestone: '19.7' },
        description: 'Signing keys of an RPM repository. Cannot be combined with another settings argument. ' \
          'Not available if the `artifact_registry_go_debian_rpm` feature flag is disabled.'
    end
  end
end
