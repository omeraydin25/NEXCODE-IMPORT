# frozen_string_literal: true

module EE
  module EventCreateService
    include ::Ai::DuoWorkflows::Concerns::LinkArtifact
    include ::Gitlab::Utils::StrongMemoize
    extend ::Gitlab::Utils::Override

    def open_epic(epic, current_user)
      create_record_event(epic, current_user, :created)
    end

    def close_epic(epic, current_user)
      create_record_event(epic, current_user, :closed)
    end

    def reopen_epic(epic, current_user)
      create_record_event(epic, current_user, :reopened)
    end

    private

    override :create_record_event
    def create_record_event(record, current_user, status, fingerprint = nil)
      super.tap do |event|
        # Events whose actor isn't the session's service account, such as notes stored under the human,
        # use the record's own link.
        workflow = request_session(current_user) || session_that_created(record, status)

        link_artifact(workflow, event, link_type: :created)
      end
    end

    override :event_author
    def event_author(record, current_user, status)
      actor = super
      return actor unless actor.service_account?

      workflow = request_session(current_user)
      return workflow.output_author(actor) if workflow

      workflow = session_that_created(record, status)
      return actor unless workflow&.service_account_id == actor.id
      return actor unless ::Feature.enabled?(:agent_presence_consolidation, workflow.resource_parent.root_ancestor)

      # Follow the stored author so the event never disagrees with the record it describes.
      record.author == workflow.user ? record.author : actor
    end

    def request_session(current_user)
      strong_memoize_with(:request_session, current_user) do
        workflow = ::Ai::FlowTriggers::CallerContext.authorized_parent_workflow_for_request(current_user)

        workflow if workflow && (!workflow.service_account_id || workflow.session_service_account?(current_user))
      rescue StandardError => e
        ::Gitlab::ErrorTracking.track_exception(
          e, workflow_id: ::Gitlab::ApplicationContext.current_context_attribute(:duo_workflow_id)
        )
        nil
      end
    end

    def session_that_created(record, status)
      strong_memoize_with(:session_that_created, record, status) do
        case record
        when ::Note
          record.agent_session
        when ::Issue
          if status == :created
            ::Ai::DuoWorkflows::WorkflowWorkItem.created_for_work_items_order_by_id_asc(record.id).first&.workflow
          end
        when ::MergeRequest
          if status == :created
            ::Ai::DuoWorkflows::WorkflowMergeRequest
              .created_for_merge_requests_order_by_id_asc(record.id).first&.workflow
          end
        end
      end
    end
  end
end
