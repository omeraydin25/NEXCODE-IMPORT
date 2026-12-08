# frozen_string_literal: true

module Security
  module DependencyFirewall
    class FetchPackageReleaseDateService
      # @!attribute [r] status
      #   @return [Symbol] a {PackageMetadata::API::PackageVersion} status: :found, :unknown or :sync_pending
      # @!attribute [r] published_at
      #   @return [Time, nil] nil unless status is :found
      Result = Data.define(:status, :published_at) do
        # @return [Boolean]
        def known?
          status == :found && published_at.present?
        end

        # @param min_age [ActiveSupport::Duration]
        # @return [Boolean] true when the version is younger than min_age or its publish date is unknown
        def too_new?(min_age)
          return true unless known?

          published_at > min_age.ago
        end
      end

      # @param name [String]
      # @param purl_type [String]
      # @param version [String]
      def initialize(name:, purl_type:, version:)
        @name = name
        @purl_type = purl_type
        @version = version
      end

      # @return [Result] always :unknown for now
      # @todo Look up the release date in PMDB: https://gitlab.com/gitlab-org/gitlab/-/work_items/637661
      def execute
        Result.new(status: :unknown, published_at: nil)
      end

      private

      attr_reader :name, :purl_type, :version
    end
  end
end
