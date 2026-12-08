# frozen_string_literal: true

module WorkItems
  module Widgets
    class AiSession
      class Build
        include Gitlab::Utils::StrongMemoize

        SESSIONS_LIMIT = 20
        ACTIVE_STATUS_GROUPS = %i[active awaiting_input].freeze
        OPEN_MERGE_REQUEST_STATES = %w[opened locked].freeze
        BUILD_MERGE_REQUEST_STATES = (OPEN_MERGE_REQUEST_STATES + %w[merged]).freeze
        MERGE_REQUEST_PRELOADS = [
          :author,
          :merge_request_reviewers,
          { target_project: [:route, { namespace: :route }] }
        ].freeze

        # @param work_item [WorkItem]
        # @param current_user [User, nil]
        def initialize(work_item, current_user)
          @work_item = work_item
          @current_user = current_user
        end

        # @return [Symbol, nil] nil when the user can read none of the newest Developer flow sessions
        def state
          return unless session
          return active_state if active?(session)
          return :failed if session.failed?
          return :canceled if session.stopped?

          finished_state
        end

        # @return [Ai::DuoWorkflows::Workflow, nil]
        def session
          sessions.find { |workflow| active?(workflow) } || sessions.first
        end
        strong_memoize_attr :session

        # @return [Array<MergeRequest>] open and merged merge requests the sessions created
        def merge_requests
          created_merge_requests.select { |merge_request| BUILD_MERGE_REQUEST_STATES.include?(merge_request.state) }
        end
        strong_memoize_attr :merge_requests

        private

        attr_reader :work_item, :current_user

        def sessions
          developer_sessions = ::Ai::DuoWorkflows::Workflow
            .for_issue(work_item.id)
            .with_workflow_definition(::Ai::Catalog::FoundationalFlow.developer_v1.reference)
            .with_preloaded_associations
            .ordered_by_id_desc
            .limit(SESSIONS_LIMIT)

          Ability.filter_allowed(current_user, :read_duo_workflow, developer_sessions)
            .reject { |workflow| ended_early_update?(workflow) }
        end
        strong_memoize_attr :sessions

        def readable_links
          return [] if sessions.empty?

          links = ::Ai::DuoWorkflows::WorkflowMergeRequest
            .where(workflow_id: sessions.map(&:id))
            .preload(merge_request: MERGE_REQUEST_PRELOADS)
            .order(:id)
            .to_a
          readable = Ability.filter_allowed(current_user, :read_merge_request, links.map(&:merge_request).uniq).to_set

          links.select { |link| readable.include?(link.merge_request) }
        end
        strong_memoize_attr :readable_links

        def created_merge_requests
          readable_links.select(&:link_type_created?).map(&:merge_request).uniq
        end
        strong_memoize_attr :created_merge_requests

        def active?(workflow)
          ACTIVE_STATUS_GROUPS.include?(workflow.status_group)
        end

        def ended_early_update?(workflow)
          workflow.source_work_item_update_implementation? && (workflow.failed? || workflow.stopped?)
        end

        def active_state
          return :awaiting_input if session.status_group == :awaiting_input

          updating? ? :updating : :developing
        end

        def updating?
          return true if session.source_work_item_update_implementation?

          readable_links.any? do |link|
            link.workflow_id == session.id && link.link_type_source? && open?(link.merge_request)
          end
        end

        def finished_state
          return ended_without_merge_requests_state if merge_requests.empty?

          open_merge_requests = merge_requests.select { |merge_request| open?(merge_request) }
          return :merged if open_merge_requests.empty?

          awaiting_reviewers = open_merge_requests.any? { |merge_request| merge_request.merge_request_reviewers.empty? }

          awaiting_reviewers ? :ready_for_review : :in_review
        end

        def ended_without_merge_requests_state
          created_merge_requests.any? ? :canceled : :needs_attention
        end

        def open?(merge_request)
          OPEN_MERGE_REQUEST_STATES.include?(merge_request.state)
        end
      end
    end
  end
end
