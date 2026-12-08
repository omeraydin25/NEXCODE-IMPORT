# frozen_string_literal: true

module ArtifactRegistry
  # The version selection both package detail types carry, so the two stay in step.
  module ExposesVersionSelection
    extend ActiveSupport::Concern

    class_methods do
      # @param milestone [String] the milestone the field ships in
      # @return [void]
      def exposes_version_selection(milestone:)
        field :version_selection,
          ::Types::ArtifactRegistry::VersionSelectionType,
          null: true,
          resolver: ::Resolvers::ArtifactRegistry::VersionSelectionResolver,
          experiment: { milestone: milestone },
          description: 'First versions of the package under the filters and sort, at most 1,000, for a bulk ' \
            'delete. Reads the version list 100 rows at a time, up to 10 reads. Can be selected once per HTTP ' \
            'request, across both selection fields. `null` for a package that is gone, and silently for a 401 or a ' \
            '403 that names no namespace state. `null` alongside a top-level error for any other failure, ' \
            'including a version outside the filters. No read starts after 10 seconds: a selection that needs ' \
            'one then fails.'

        nil
      end
    end
  end
end
