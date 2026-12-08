# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module API
    # The licenses PMDB holds for one package version: SPDX expressions when it has any,
    # otherwise SPDX identifiers.
    #
    # @!attribute spdx_identifiers [Array<String, nil>]
    # @!attribute spdx_expressions [Array<String>]
    class LicenseSet < Data.define(:spdx_identifiers, :spdx_expressions); end
  end
end
