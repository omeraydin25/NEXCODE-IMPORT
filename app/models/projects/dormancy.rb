# frozen_string_literal: true

module Projects
  class Dormancy
    def self.dormant(projects)
      project_statistics = ::ProjectStatistics.arel_table
      minimum_size_mb = ::Gitlab::CurrentSettings.inactive_projects_min_size_mb.megabytes
      last_activity_cutoff = ::Gitlab::CurrentSettings.inactive_projects_send_warning_email_after_months.months.ago

      projects.joins(:statistics)
        .where(project_statistics[:storage_size].gt(minimum_size_mb))
        .where('last_activity_at < ?', last_activity_cutoff) # rubocop:disable Rails/WhereRange -- keeps the original SQL unchanged
    end

    def initialize(project)
      @project = project
    end

    def dormant?
      minimum_size = ::Gitlab::CurrentSettings.inactive_projects_min_size_mb.megabytes
      cutoff = ::Gitlab::CurrentSettings.inactive_projects_send_warning_email_after_months.months.ago

      (project.statistics || project.build_statistics).storage_size > minimum_size && project.last_activity_at < cutoff
    end

    private

    attr_reader :project
  end
end

Projects::Dormancy.prepend_mod
