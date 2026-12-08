# frozen_string_literal: true

module EE
  module API
    module Entities
      module Project
        extend ActiveSupport::Concern

        class_methods do
          extend ::Gitlab::Utils::Override

          override :preload_relation
          def preload_relation(projects_relation, options = {})
            super(projects_relation).with_compliance_management_frameworks.with_group_saml_provider.with_invited_groups.with_security_setting
          end
        end

        prepended do
          expose :approvals_before_merge, documentation: { type: 'Integer', desc: '[Deprecated](https://gitlab.com/gitlab-org/gitlab/-/work_items/353097) in GitLab 16.0. Use the merge request approvals API instead. Number of approvals required before a merge request can merge. Premium and Ultimate only.' }, if: ->(project, _) { project.feature_available?(:merge_request_approvers) }
          expose :mirror, documentation: { type: 'Boolean', desc: 'If `true`, the project is a pull mirror. Premium and Ultimate only, or Free on GitLab Self-Managed with [Registration Features](https://docs.gitlab.com/administration/settings/usage_statistics/#registration-features-program) turned on.' }, if: ->(project, _) { project.feature_available?(:repository_mirrors) }
          expose :mirror_user_id, documentation: { type: 'Integer', desc: 'ID of the user who set up the mirror. Returned only if the project is a mirror.' }, if: ->(project, _) { project.mirror? }
          expose :mirror_trigger_builds, documentation: { type: 'Boolean', desc: 'If `true`, mirror updates trigger pipelines. Returned only if the project is a mirror.' }, if: ->(project, _) { project.mirror? }
          expose :only_mirror_protected_branches, documentation: { type: 'Boolean', desc: 'If `true`, only protected branches are mirrored. Returned only if the project is a mirror.' }, if: ->(project, _) { project.mirror? }
          expose :mirror_overwrites_diverged_branches, documentation: { type: 'Boolean', desc: 'If `true`, the mirror overwrites diverged branches. Returned only if the project is a mirror.' }, if: ->(project, _) { project.mirror? }
          expose :external_authorization_classification_label,
            documentation: { type: 'String', desc: 'External authorization classification label. Premium and Ultimate only.' },
            if: ->(_, _) { License.feature_available?(:external_authorization_service_api_management) }
          # Expose old field names with the new permissions methods to keep API compatible
          # TODO: remove in API v5, replaced by *_access_level
          expose :requirements_enabled, documentation: { type: 'Boolean', desc: 'Deprecated. Use `requirements_access_level` instead. If `true`, requirements management is enabled.' } do |project, options|
            project.feature_available?(:requirements, options[:current_user])
          end
          expose(:requirements_access_level, documentation: { type: 'String', desc: 'Access level for the requirements feature. Possible values: `disabled`, `private`, or `enabled`.' }) { |project, _| project_feature_string_access_level(project, :requirements) }

          expose :security_and_compliance_enabled, documentation: { type: 'Boolean', desc: 'If `true`, security and compliance features are enabled.' } do |project, options|
            project.feature_available?(:security_and_compliance, options[:current_user])
          end
          expose :secret_push_protection_enabled, documentation: { type: 'Boolean', desc: 'If `true`, secret push protection is enabled. To change it, use the project security settings API. Ultimate only. Returned only for users with at least the Developer role, or the Security Manager role.' }, if: ->(project, options) { Ability.allowed?(options[:current_user], :read_secret_push_protection_info, project) } do |project|
            project.security_setting&.secret_push_protection_enabled
          end
          expose :secret_push_protection_enabled,
            as: :pre_receive_secret_detection_enabled,
            documentation: { type: 'Boolean', desc: '[Deprecated](https://gitlab.com/gitlab-org/gitlab/-/issues/514413) in GitLab 17.9. Use `secret_push_protection_enabled` instead. If `true`, secret push protection is enabled. Ultimate only. Returned only for users with at least the Developer role, or the Security Manager role.' },
            if: ->(project, options) { Ability.allowed?(options[:current_user], :read_secret_push_protection_info, project) } do |project|
            project.security_setting&.secret_push_protection_enabled
          end
          expose :compliance_frameworks, documentation: { type: 'String', is_array: true, desc: 'Names of the compliance frameworks applied to the project.' } do |project, _|
            project.compliance_management_frameworks_names
          end
          expose :issues_template, documentation: { type: 'String', desc: 'Default description for issues, parsed as GitLab Flavored Markdown. Premium and Ultimate only.' }, if: ->(project, options) do
            project.feature_available?(:issuable_default_templates) &&
              Ability.allowed?(options[:current_user], :read_issue, project)
          end
          expose :merge_requests_template, documentation: { type: 'String', desc: 'Default description for merge requests, parsed as GitLab Flavored Markdown. Premium and Ultimate only.' }, if: ->(project, options) do
            project.feature_available?(:issuable_default_templates) &&
              Ability.allowed?(options[:current_user], :read_merge_request, project)
          end
          expose :restrict_pipeline_cancellation_role, as: :ci_restrict_pipeline_cancellation_role, documentation: { type: 'String', desc: 'Minimum role required to cancel pipelines. Premium and Ultimate only. Returned only for users with at least the Maintainer role.' }, if: ->(project, options) {
            project.ci_cancellation_restriction.feature_available? &&
              Ability.allowed?(options[:current_user], :admin_project, project)
          }
          expose :merge_pipelines_enabled?, as: :merge_pipelines_enabled, documentation: { type: 'Boolean', desc: 'If `true`, merged results pipelines are enabled. Premium and Ultimate only, or Free on GitLab Self-Managed with [Registration Features](https://docs.gitlab.com/administration/settings/usage_statistics/#registration-features-program) turned on.' }, if: ->(project, _) { project.feature_available?(:merge_pipelines) }
          expose :merge_trains_enabled?, as: :merge_trains_enabled, documentation: { type: 'Boolean', desc: 'If `true`, merge trains are enabled. Premium and Ultimate only.' }, if: ->(project, _) { project.feature_available?(:merge_pipelines) }
          expose :merge_trains_skip_train_allowed?, as: :merge_trains_skip_train_allowed, documentation: { type: 'Boolean', desc: 'If `true`, merge requests can skip the merge train. Premium and Ultimate only.' }, if: ->(project, _) { project.feature_available?(:merge_pipelines) }
          expose :merge_train_enforcement, documentation: { type: 'String', desc: 'Merge train enforcement level. Possible values: `allow_bypass`, `enforce_for_all_users`, or `enforce_with_owner_override`. Has no effect unless merge trains are enabled for the project. Premium and Ultimate only. [Introduced](https://gitlab.com/gitlab-org/gitlab/-/issues/597962) in GitLab 19.2.' }, if: ->(project, _) { project.feature_available?(:merge_trains) }
          expose :max_pipelines_per_merge_train, documentation: { type: 'Integer', desc: 'Maximum number of parallel pipelines per merge train. Premium and Ultimate only.' }, if: ->(project, _) { project.feature_available?(:merge_trains) }
          expose :only_allow_merge_if_all_status_checks_passed, documentation: { type: 'Boolean', desc: 'If `true`, merges are allowed only if all status checks have passed. Ultimate only.' }, if: ->(project, _) { project.feature_available?(:external_status_checks) }
          expose :allow_pipeline_trigger_approve_deployment, documentation: { type: 'Boolean', desc: 'If `true`, pipeline triggers can approve deployments. Premium and Ultimate only.' }, if: ->(project, _) { project.feature_available?(:protected_environments) }
          expose :prevent_merge_without_jira_issue, documentation: { type: 'Boolean', desc: 'If `true`, merge requests require an associated Jira issue. Ultimate only.' }, if: ->(project, _) { project.feature_available?(:jira_issue_association_enforcement) }
          expose :auto_duo_code_review_enabled, documentation: { type: 'Boolean' }, if: ->(project, _) { ::Gitlab::Duo::CodeReview.automatic_review_available?(project) }
          expose :duo_code_review_decisions_enabled, documentation: { type: 'Boolean' }, if: ->(project, _) { ::Gitlab::Duo::CodeReview.decisions_settings_available?(project) }
          expose :duo_code_review_depth_allowed, as: :duo_code_review_level_allowed, documentation: { type: 'Boolean' }, if: ->(project, _) { ::Gitlab::Duo::CodeReview.level_settings_available?(project) }
          expose :duo_code_review_default_depth, as: :duo_code_review_default_level, documentation: { type: 'String', example: 'lite' }, if: ->(project, _) { ::Gitlab::Duo::CodeReview.level_settings_available?(project) }
          expose :reviewer_assignment_strategy, documentation: { type: 'String', example: 'code_owners', desc: 'Strategy used to automatically assign reviewers to merge requests. Possible values: `disabled` or `code_owners`. Projects configured before GitLab 19.4 can also return `dap_powered`. Premium and Ultimate only. [Introduced](https://gitlab.com/gitlab-org/gitlab/-/issues/601621) in GitLab 19.2.' }, if: ->(project, _) { project.reviewer_auto_assignment_available? }
          expose :duo_remote_flows_enabled, documentation: { type: 'Boolean', desc: 'If `true`, GitLab Duo remote flows are enabled. Premium and Ultimate only.' }, if: ->(project, _) { project.licensed_feature_available?(:ai_workflows) }
          expose :duo_foundational_flows_enabled, documentation: { type: 'Boolean', desc: 'If `true`, GitLab Duo foundational flows are enabled. Premium and Ultimate only.' }, if: ->(project, _) { project.licensed_feature_available?(:ai_workflows) }
          expose :duo_scheduled_triggers_enabled, as: :duo_scheduled_automations_enabled,
            documentation: { type: 'Boolean', desc: 'If `true`, GitLab Duo scheduled automations are enabled. Premium and Ultimate only. [Introduced](https://gitlab.com/gitlab-org/gitlab/-/work_items/634139) in GitLab 19.6.' },
            if: ->(project, _) { project.licensed_feature_available?(:ai_workflows) }
          expose :duo_sast_fp_detection_enabled, documentation: { type: 'Boolean', desc: 'If `true`, GitLab Duo SAST false positive detection is enabled. Ultimate only.' }, if: ->(project, _) { project.licensed_feature_available?(:ai_features) }
          expose :duo_secret_detection_fp_enabled, documentation: { type: 'Boolean' }, if: ->(project, _) { project.licensed_feature_available?(:ai_features) }
          expose :duo_dependency_bump_breaking_changes_enabled, documentation: { type: 'Boolean' }, if: ->(project, _) { project.licensed_feature_available?(:ai_features) }
          expose :duo_sast_vr_workflow_enabled, documentation: { type: 'Boolean', desc: 'If `true`, the GitLab Duo SAST vulnerability resolution workflow is enabled. Ultimate only.' }, if: ->(project, _) { project.licensed_feature_available?(:ai_features) }
          expose :web_based_commit_signing_enabled, documentation: { type: 'Boolean', desc: 'If `true`, web-based commit signing is enabled. Returned only on GitLab.com, for users with at least the Maintainer role.' }, if: ->(project, options) do
            ::Gitlab::Saas.feature_available?(:repositories_web_based_commit_signing) &&
              Ability.allowed?(options[:current_user], :admin_project, project)
          end
          expose :spp_repository_pipeline_access,
            documentation: { type: 'Boolean', desc: 'If `true`, users and tokens get read-only access to security policy configurations for enforcement in linked CI/CD projects. Ultimate only.' },
            if: ->(project, _) { project.feature_available?(:security_orchestration_policies) }
          expose :security_policy_pipeline_must_succeed,
            documentation: { type: 'Boolean', desc: 'Require all security policy pipelines to succeed before merge requests can be merged.' },
            if: ->(project, _) { project.licensed_feature_available?(:security_orchestration_policies) && ::Feature.enabled?(:security_policy_pipeline_check, project) }
          expose :merge_request_title_regex,
            documentation: { type: 'String', example: '/Title of merge request/', desc: 'Regular expression that merge request titles must match. Premium and Ultimate only.' },
            if: ->(project, _) { project.licensed_feature_available?(:merge_request_title_regex_check) }
          expose :merge_request_title_regex_description,
            documentation: { type: 'String', example: 'This requires the title to include a Jira label', desc: 'Description of the merge request title regular expression. Premium and Ultimate only.' },
            if: ->(project, _) { project.licensed_feature_available?(:merge_request_title_regex_check) }
        end
      end
    end
  end
end
