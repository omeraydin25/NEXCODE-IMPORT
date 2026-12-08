# frozen_string_literal: true

module API
  module Ai
    module DuoWorkflows
      module Tools
        module RiskAssessment
          # Writeback endpoint for the risk assessment flow. Internal
          # tool endpoints (callable only by Duo Workflow Service via
          # composite identity, never by ordinary API tokens) live under this
          # tools namespace, one module per tool.
          class Results < ::API::Base
            include APIGuard

            helpers ::API::Helpers::DuoWorkflowHelpers

            allow_access_with_scope :ai_workflows

            feature_category :dap_code_review

            before do
              authenticate!
            end

            helpers do
              include ::Gitlab::Utils::StrongMemoize

              def flow
                ::Ai::Catalog::FoundationalFlow.risk_assessment_v1
              end

              def project_from_params
                find_project!(params[:project_id])
              end
              strong_memoize_attr :project_from_params

              def merge_request_from_params
                find_project_merge_request(params[:merge_request_iid], project: project_from_params)
              end
              strong_memoize_attr :merge_request_from_params

              def workflow_from_params
                ::Ai::DuoWorkflows::Workflow
                  .for_merge_request(merge_request_from_params)
                  .with_workflow_definition(flow.reference)
                  .find(params[:workflow_id])
              end
              strong_memoize_attr :workflow_from_params
            end

            namespace :ai do
              namespace :duo_workflows do
                namespace :tools do
                  namespace :risk_assessment do
                    desc 'Submit risk assessment results for a merge request' do
                      detail 'Submits the risk level and reason for each area produced by the risk assessment flow.'
                      tags ['gitlab_duo_workflows']
                      success code: 204
                      failure [
                        { code: 400, message: 'Validation failed' },
                        { code: 401, message: 'Unauthorized' },
                        { code: 403, message: 'Forbidden' },
                        { code: 404, message: 'Not found' }
                      ]
                    end
                    params do
                      requires :project_id, type: String,
                        desc: 'The ID or path of the project'
                      requires :merge_request_iid, type: Integer,
                        desc: 'The IID of the merge request'
                      requires :workflow_id, type: Integer,
                        desc: 'ID of the Duo workflow session that produced the assessment'
                      requires :diff_sha, type: String, allow_blank: false, regexp: /\A[0-9a-f]{40}(?:[0-9a-f]{24})?\z/,
                        desc: 'The full SHA of the diff revision the areas were assessed against'
                      requires :areas, type: Array, limit: 1000, allow_blank: false,
                        desc: 'The risk level and reason for each area the merge request touches' do
                        requires :name, type: String, limit: 255, allow_blank: false,
                          desc: 'Name of the area, as the area definition spells it'
                        requires :level, type: String, values: %w[low medium high critical], allow_blank: false,
                          desc: 'Risk level of the change in this area'
                        requires :reason, type: String, limit: 1024, allow_blank: false,
                          desc: 'The file or the change that decided the risk level'
                      end
                    end
                    route_setting :lifecycle, :experiment
                    route_setting :authorization, skip_granular_token_authorization: :ai_workflows_oauth_auth
                    post :results do
                      verify_flow_composite_identity!(flow, project_from_params)

                      result = ::Gitlab::Duo::RiskAssessment::UpdateResultsService.new(
                        merge_request: merge_request_from_params,
                        workflow: workflow_from_params,
                        diff_sha: params[:diff_sha],
                        areas: params[:areas]
                      ).execute

                      bad_request!(result.message) if result.error?

                      no_content!
                    end
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
