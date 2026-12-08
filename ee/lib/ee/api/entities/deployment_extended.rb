# frozen_string_literal: true

module EE
  module API
    module Entities
      module DeploymentExtended
        extend ActiveSupport::Concern

        prepended do
          expose :pending_approval_count, documentation: {
            type: 'Integer', example: 0,
            desc: 'Number of approvals the deployment still needs. Is `0` unless the environment is protected. ' \
              'Premium and Ultimate only.'
          }
          expose :approvals, using: ::API::Entities::Deployments::Approval,
            documentation: {
              type: '::API::Entities::Deployments::Approval', is_array: true,
              desc: 'Approvals and rejections of the deployment. Premium and Ultimate only.'
            }
          expose :approval_summary, using: ::API::Entities::Deployments::ApprovalSummary,
            documentation: {
              type: '::API::Entities::Deployments::ApprovalSummary',
              desc: 'Approval status of the deployment for each approval rule of the protected environment. ' \
                'Premium and Ultimate only.'
            }
        end
      end
    end
  end
end
