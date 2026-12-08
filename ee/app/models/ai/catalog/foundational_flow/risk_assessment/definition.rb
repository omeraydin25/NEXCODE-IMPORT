# frozen_string_literal: true

module Ai
  module Catalog
    class FoundationalFlow
      module RiskAssessment
        module Definition
          module_function

          REFERENCE = 'risk_assessment/v1'
          private_constant :REFERENCE

          def configuration
            {
              foundational_flow_reference: REFERENCE,
              display_name: s_(
                "FoundationalFlow|Risk Assessment"
              ),
              description: s_(
                "FoundationalFlow|Assess the risk of a merge request in each area your criteria define, " \
                  "so review effort goes to the changes that need it."
              ),
              avatar: "gitlab-duo-flow.png",
              feature_maturity: "experimental",
              ai_feature: "risk_assessment",
              coding_environment: "none",
              ultimate_only: true,
              feature_flag: "duo_mr_risk_assessment",
              agent_privileges: [
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_ONLY_GITLAB,
                ::Ai::DuoWorkflows::Workflow::AgentPrivileges::READ_WRITE_GITLAB
              ],
              suppress_agent_session_note: true,
              suppress_progress_note: true,
              supported_resource_types: [::MergeRequest],
              triggers: [
                ::Ai::FlowTrigger::EVENT_TYPES[:merge_request]
              ],
              default_trigger_filter: {
                'merge_request' => {
                  'rules' => [
                    { 'field' => 'action', 'operator' => 'in', 'value' => %w[created pushed] }
                  ]
                }
              },
              run_eligibility_resolver: RunEligibility,
              additional_context_resolver: Context
            }
          end
        end
      end
    end
  end
end
