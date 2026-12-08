# frozen_string_literal: true

module Gitlab
  module Ai
    # `enabled?` is true when `dap_software_factory` is on for the container or for its top-level namespace.
    # A subgroup between them does not count. So one project can turn on the flag without the rest of its group.
    # Code that starts work or shows the feature calls `available?`, not `enabled?`.
    module SoftwareFactory
      def self.enabled?(container)
        Feature.enabled?(:dap_software_factory, container.root_ancestor) ||
          Feature.enabled?(:dap_software_factory, container)
      end

      # @note `enabled?` is only the flag. EE also requires Duo features and the AI Catalog before any work runs.
      def self.available?(container)
        enabled?(container)
      end
    end
  end
end

Gitlab::Ai::SoftwareFactory.prepend_mod
