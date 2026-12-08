# frozen_string_literal: true

module Gitlab
  module Usage
    module Metrics
      module Instrumentations
        class PackageRegistryMetadataSyncActivationByTypeMetric < GenericMetric
          def value
            ::PackageMetadata::SyncConfiguration.permitted_purl_types # rubocop:todo Gitlab/PackageMetadataBoundary -- Moves behind a PMDB metrics boundary in https://gitlab.com/gitlab-org/gitlab/-/work_items/642956
          end
        end
      end
    end
  end
end
