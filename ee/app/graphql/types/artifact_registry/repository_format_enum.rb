# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class RepositoryFormatEnum < BaseEnum
      graphql_name 'ArtifactRegistryRepositoryFormat'
      description 'Package format an Artifact Registry repository holds.'

      value 'DOCKER', value: 'docker', description: 'Docker images.'
      value 'OCI', value: 'oci', description: 'OCI artifacts.'
      value 'MAVEN', value: 'maven', description: 'Maven packages.'
      value 'NPM', value: 'npm', description: 'npm packages.'
      value 'GO', value: 'go', experiment: { milestone: '19.7' },
        description: 'Go modules. Requires the `artifact_registry_go_debian_rpm` feature flag to ' \
          'create a repository, test an upstream connection, remove an upstream association, read its ' \
          'packages and versions, or delete its artifacts and versions.'
      value 'RPM', value: 'rpm', experiment: { milestone: '19.7' },
        description: 'RPM packages. Requires the `artifact_registry_go_debian_rpm` feature flag to ' \
          'create a repository, test an upstream connection, remove an upstream association, read its ' \
          'packages and versions, or delete its artifacts and versions.'
      value 'DEBIAN', value: 'debian', experiment: { milestone: '19.7' },
        description: 'Debian packages. Requires the `artifact_registry_go_debian_rpm` feature flag to ' \
          'create a repository, test an upstream connection, remove an upstream association, read its ' \
          'packages and versions, or delete its artifacts and versions.'
    end
  end
end
