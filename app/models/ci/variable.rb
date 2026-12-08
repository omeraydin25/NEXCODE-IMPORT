# frozen_string_literal: true

module Ci
  class Variable < Ci::ApplicationRecord
    include Ci::HasVariable
    include Ci::Maskable
    include Ci::RawVariable
    include Ci::HidableVariable
    include Limitable
    include Ci::SizeLimitedVariable
    include Ci::CountLimitedVariable
    include Presentable

    ignore_column :value, remove_with: '19.1', remove_after: '2026-05-21' # https://gitlab.com/gitlab-org/gitlab/-/work_items/592747
    ignore_column :allowed_in_workloads, remove_with: '19.9', remove_after: '2027-01-21' # https://gitlab.com/gitlab-org/gitlab/-/work_items/643749

    prepend HasEnvironmentScope

    belongs_to :project

    validates :description, length: { maximum: 255 }, allow_blank: true
    validates :key, uniqueness: {
      scope: [:project_id, :environment_scope],
      message: "(%{value}) has already been taken"
    }

    scope :unprotected, -> { where(protected: false) }
    scope :by_environment_scope, ->(environment_scope) { where(environment_scope: environment_scope) }
    scope :masked, -> { where(masked: true) }

    self.limit_name = 'project_ci_variables'
    self.limit_scope = :project
    self.count_limit_name = :ci_project_variables_count
    self.count_limit_scope = :project

    def self.limits_doc_link
      Rails.application.routes.url_helpers.help_page_url(
        'ci/variables/_index.md', anchor: 'project-and-group-variable-limits'
      )
    end

    def audit_details
      key
    end

    private

    def size_limit_owner
      project
    end
    alias_method :count_limit_owner, :size_limit_owner

    def size_limit_enforced?
      Feature.enabled?(:ci_project_variable_limits, size_limit_actor, type: :beta)
    end
    alias_method :count_limit_enforced?, :size_limit_enforced?
  end
end

Ci::Variable.prepend_mod
