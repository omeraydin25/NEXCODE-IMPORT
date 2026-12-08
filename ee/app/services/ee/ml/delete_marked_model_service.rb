# frozen_string_literal: true

module EE
  module Ml
    module DeleteMarkedModelService
      extend ::Gitlab::Utils::Override

      private

      override :mark_packages
      def mark_packages(package_ids)
        packages = ::Packages::Package.id_in(package_ids).not_pending_destruction.including_project_route.to_a

        super.tap { ::Packages::CreateAuditEventsService.new(packages).execute if packages.any? }
      end
    end
  end
end
