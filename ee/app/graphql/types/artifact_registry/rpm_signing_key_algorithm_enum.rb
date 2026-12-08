# frozen_string_literal: true

module Types
  module ArtifactRegistry
    class RpmSigningKeyAlgorithmEnum < BaseEnum
      graphql_name 'ArtifactRegistryRpmSigningKeyAlgorithm'
      description 'Algorithm of an Artifact Registry RPM signing key.'

      value 'RSA3072', value: 'rsa3072', experiment: { milestone: '19.7' }, description: 'RSA with a 3072-bit key.'
      value 'RSA4096', value: 'rsa4096', experiment: { milestone: '19.7' }, description: 'RSA with a 4096-bit key.'
    end
  end
end
