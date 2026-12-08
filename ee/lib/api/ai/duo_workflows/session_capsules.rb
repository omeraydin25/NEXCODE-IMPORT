# frozen_string_literal: true

module API
  module Ai
    module DuoWorkflows
      class SessionCapsules < ::API::Base
        include PaginationParams
        include APIGuard

        LATEST = 'latest'
        CAPSULE_ID_REGEXP = /\A(?:#{LATEST}|\d+)\z/

        # The DAP CI job token carries ai_workflows but not api, so this class allows the scope on every route.
        allow_access_with_scope :ai_workflows

        feature_category :duo_agent_platform
        urgency :low

        before { authenticate! }

        helpers ::API::Helpers::DuoWorkflowHelpers

        helpers do
          # @note A composite identity token already resolves current_user to the human the
          #   service account acts for.
          def find_workflow!(id)
            workflow = ::Ai::DuoWorkflows::Workflow.for_user_with_id!(current_user.id, id)

            unless Ability.allowed?(current_user, :read_duo_workflow, workflow)
              forbidden_if_identity_verification_required!(workflow.resource_parent)
              forbidden_if_ip_restricted!(workflow.resource_parent)
              forbidden!
            end

            # Capsules hold a project checkout, so sessions without a project have none.
            not_found! unless workflow.project && Feature.enabled?(:duo_workflow_session_capsules, workflow.project)
            # A capsule holds working-tree content, which a metadata-only session must not keep.
            forbidden!('Session keeps metadata only') if workflow.metadata_content_retention?

            workflow
          end

          # @note A session in a final status is never resumed, so a capsule for it would never be
          #   restored. Concurrent uploads are not locked: the newer capsule becomes the latest.
          def check_capsule_upload_allowed!(workflow)
            return unless workflow.status_terminal?

            unprocessable_entity!("Session has status '#{workflow.status_name}' and cannot be resumed")
          end

          def find_capsule!(workflow, capsule_id)
            capsules = workflow.session_capsules.not_expired
            capsule = capsule_id == LATEST ? capsules.order_by_created_at_desc.first : capsules.find_by_id(capsule_id)

            not_found!('Session capsule') unless capsule

            capsule
          end
        end

        namespace :ai do
          namespace :duo_workflows do
            namespace :workflows do
              params do
                requires :workflow_id, type: Integer, desc: 'The ID of the session', documentation: { example: 1 }
              end
              route_param :workflow_id do
                resource :capsules do
                  desc 'Authorize a session capsule upload' do
                    detail 'Workhorse calls this endpoint before it accepts the capsule file.'
                    tags %w[gitlab_duo_workflows]
                    success code: 200
                    failure [
                      { code: 401, message: 'Unauthorized' },
                      { code: 403, message: 'Forbidden' },
                      { code: 404, message: 'Not found' },
                      { code: 422, message: 'Unprocessable entity' }
                    ]
                  end
                  route_setting :lifecycle, :experiment
                  route_setting :authorization, skip_granular_token_authorization: :workhorse_pre_authorization
                  post :authorize do
                    require_gitlab_workhorse!

                    workflow = find_workflow!(params[:workflow_id])
                    authorize!(:update_duo_workflow, workflow)
                    check_capsule_upload_allowed!(workflow)

                    status 200
                    content_type ::Gitlab::Workhorse::INTERNAL_API_CONTENT_TYPE

                    ::Ai::DuoWorkflows::SessionCapsuleUploader.workhorse_authorize(
                      has_length: false,
                      maximum_size: ::Ai::DuoWorkflows::SessionCapsule::MAX_FILE_SIZE
                    )
                  end

                  desc 'Upload a session capsule' do
                    detail 'Stores a tar of the session state that a CI job did not push, so the job that ' \
                      'resumes the session can restore it.'
                    tags %w[gitlab_duo_workflows]
                    consumes %w[multipart/form-data]
                    success code: 201, model: ::API::Entities::Ai::DuoWorkflows::SessionCapsule
                    failure [
                      { code: 400, message: 'Validation failed' },
                      { code: 401, message: 'Unauthorized' },
                      { code: 403, message: 'Forbidden' },
                      { code: 404, message: 'Not found' },
                      { code: 422, message: 'Unprocessable entity' }
                    ]
                  end
                  params do
                    requires :file, type: ::API::Validations::Types::WorkhorseFile,
                      desc: 'The capsule tar file', documentation: { type: 'file' }
                    optional :thread_ts, type: String, limit: 255,
                      desc: 'The checkpoint thread the capsule was taken at',
                      documentation: { example: '1f0a3b2c-4d5e-6f70-8192-a3b4c5d6e7f8' }
                  end
                  route_setting :lifecycle, :experiment
                  route_setting :authorization, permissions: :update_duo_workflow, boundary_type: :user
                  post do
                    require_gitlab_workhorse!

                    workflow = find_workflow!(params[:workflow_id])
                    authorize!(:update_duo_workflow, workflow)
                    check_capsule_upload_allowed!(workflow)

                    # CarrierWave caches the upload under the client's file name, which can't exceed 255 bytes.
                    if params[:file].original_filename.bytesize > ::Ai::DuoWorkflows::SessionFile::MAX_FILENAME_LENGTH
                      bad_request!('File name is too long')
                    end

                    capsule = workflow.session_capsules.new(
                      thread_ts: params[:thread_ts],
                      size: params[:file].size,
                      file: params[:file]
                    )

                    render_validation_error!(capsule) unless capsule.save

                    present capsule, with: ::API::Entities::Ai::DuoWorkflows::SessionCapsule
                  end

                  desc 'List session capsules' do
                    detail 'Lists the capsules of a session that have not expired, newest first.'
                    tags %w[gitlab_duo_workflows]
                    is_array true
                    success code: 200, model: ::API::Entities::Ai::DuoWorkflows::SessionCapsule
                    failure [
                      { code: 401, message: 'Unauthorized' },
                      { code: 403, message: 'Forbidden' },
                      { code: 404, message: 'Not found' }
                    ]
                  end
                  params do
                    optional :thread_ts, type: String, limit: 255,
                      desc: 'Return only capsules taken at this checkpoint thread',
                      documentation: { example: '1f0a3b2c-4d5e-6f70-8192-a3b4c5d6e7f8' }
                    use :pagination
                  end
                  route_setting :lifecycle, :experiment
                  route_setting :authorization, permissions: :read_duo_workflow, boundary_type: :user
                  get do
                    workflow = find_workflow!(params[:workflow_id])

                    capsules = workflow.session_capsules.not_expired.order_by_created_at_desc
                    capsules = capsules.for_thread_ts(params[:thread_ts]) if params[:thread_ts].present?

                    present paginate(capsules), with: ::API::Entities::Ai::DuoWorkflows::SessionCapsule
                  end

                  desc 'Download a session capsule' do
                    detail 'Downloads the capsule tar file. Expired capsules are not found.'
                    tags %w[gitlab_duo_workflows]
                    produces %w[application/x-tar]
                    success code: 200
                    failure [
                      { code: 401, message: 'Unauthorized' },
                      { code: 403, message: 'Forbidden' },
                      { code: 404, message: 'Not found' }
                    ]
                  end
                  params do
                    requires :capsule_id, type: String, regexp: CAPSULE_ID_REGEXP,
                      desc: 'The ID of the capsule, or `latest` for the newest capsule',
                      documentation: { example: 'latest' }
                  end
                  route_setting :lifecycle, :experiment
                  route_setting :authorization, permissions: :read_duo_workflow, boundary_type: :user
                  get ':capsule_id/download' do
                    workflow = find_workflow!(params[:workflow_id])
                    # A capsule holds source code, so it needs the same access as reading the repository.
                    forbidden! unless Ability.allowed?(current_user, :read_code, workflow.project)

                    capsule = find_capsule!(workflow, params[:capsule_id])

                    # The CLI restores from inside the sandbox, which can't reach the object storage host.
                    present_carrierwave_file!(
                      capsule.file,
                      supports_direct_download: false,
                      content_disposition: 'attachment',
                      content_type: 'application/x-tar'
                    )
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
