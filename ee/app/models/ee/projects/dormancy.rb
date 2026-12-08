# frozen_string_literal: true

module EE
  module Projects
    module Dormancy
      extend ActiveSupport::Concern
      extend ::Gitlab::Utils::Override

      class_methods do
        extend ::Gitlab::Utils::Override

        override :dormant
        def dormant(projects)
          return super unless ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions)

          statistics = ::ProjectStatistics.arel_table
          minimum_size_mb = ::Gitlab::CurrentSettings.inactive_projects_min_size_mb.megabytes
          last_activity_cutoff = ::Gitlab::CurrentSettings.inactive_projects_send_warning_email_after_months.months.ago

          projects.for_plan_name(::GitlabSubscriptions::SystemDefined::Plan.default_plans)
            .joins(:statistics)
            .where(statistics[:storage_size].gt(minimum_size_mb))
            .where('last_activity_at < ?', last_activity_cutoff) # rubocop:disable Rails/WhereRange -- keeps the original SQL unchanged
        end
      end

      override :dormant?
      def dormant?
        ::Gitlab::Saas.feature_available?(:gitlab_com_subscriptions) && project.root_namespace.paid? ? false : super
      end
    end
  end
end
