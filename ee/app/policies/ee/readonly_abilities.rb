# frozen_string_literal: true

module EE
  module ReadonlyAbilities
    extend ActiveSupport::Concern

    READONLY_ABILITIES = %i[
      _update_owned_trigger
      admin_build
      admin_cluster
      admin_container_image
      admin_feature_flag
      admin_merge_request
      admin_pipeline
      admin_pipeline_schedule
      admin_software_license_policy
      admin_vulnerability
      admin_wiki
      confirm_vulnerability
      create_commit_status
      create_container_repository_protection_rule
      create_environment_terminal
      create_merge_request_from
      create_merge_request_in
      create_package
      create_release
      create_repository_tag
      create_test_case
      create_vulnerability_feedback
      delete_container_repository_protection_rule
      delete_iteration
      delete_pipeline_schedule
      delete_repository_tag
      delete_snippet
      delete_wiki
      dismiss_vulnerability
      push_to_delete_protected_branch
      reset_feature_flags_client_token
      resolve_vulnerability
      revert_vulnerability
      update_approvers
      update_container_repository_protection_rule
      update_finding_custom_risk_score
      update_release
      update_repository_tag
      update_vulnerability_feedback
      update_vulnerability_label
      update_vulnerability_severity
    ].freeze

    READONLY_FEATURES = %i[
      merge_request
      snippet
      wiki
      pipeline
      pipeline_schedule
      build
      trigger
      environment
      deployment
      container_image
      cluster
      vulnerability
      feature_flag
      iteration
    ].freeze

    class_methods do
      def readonly_abilities
        READONLY_ABILITIES
      end

      def readonly_features
        READONLY_FEATURES
      end
    end
  end
end
