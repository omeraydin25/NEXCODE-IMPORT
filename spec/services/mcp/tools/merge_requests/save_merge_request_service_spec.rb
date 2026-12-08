# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::MergeRequests::SaveMergeRequestService, feature_category: :mcp_server do
  let(:create_tool) do
    instance_double(Mcp::Tools::Base::ApiTool, name: :create_merge_request, settings: { resource_name: 'project' })
  end

  let(:update_tool) do
    instance_double(Mcp::Tools::Base::ApiTool, name: :update_merge_request,
      settings: { resource_name: 'merge request' })
  end

  let(:tools) { [create_tool, update_tool] }
  let(:service) { described_class.new(tools: tools) }

  describe '.tool_name' do
    it 'returns the aggregated tool name' do
      expect(described_class.tool_name).to eq('save_merge_request')
    end
  end

  describe '.tool_aliases' do
    it 'preserves the folded create and update tool names' do
      expect(described_class.tool_aliases).to contain_exactly('create_merge_request', 'update_merge_request')
    end
  end

  describe '#description' do
    it 'tells agents how to change only to-dos' do
      expect(service.description.squish).to include(
        'To change only to-dos, provide merge_request_iid and todo_action. todos_updated reports how many ' \
          'to-dos changed.'
      )
    end
  end

  describe '#annotations' do
    it 'is a destructive write tool' do
      expect(service.annotations).to eq({
        title: 'Create or update merge request',
        readOnlyHint: false,
        destructiveHint: true,
        idempotentHint: false,
        openWorldHint: true
      })
    end
  end

  describe '#input_schema' do
    it 'matches the advertised contract' do
      expect(service.input_schema).to eq(
        {
          type: 'object',
          properties: {
            project_id: {
              type: 'string',
              description: 'ID or full path of the project.'
            },
            merge_request_iid: {
              type: 'integer',
              description: 'Internal ID of the merge request. Provide to update an existing ' \
                'merge request; omit to create a new one.'
            },
            title: {
              type: 'string',
              description: 'Title of the merge request. Required when creating.'
            },
            description: {
              type: 'string',
              description: 'Description of the merge request.'
            },
            source_branch: {
              type: 'string',
              description: 'Source branch. Required when creating.'
            },
            target_branch: {
              type: 'string',
              description: 'Target branch. Required when creating.'
            },
            target_project_id: {
              type: 'integer',
              description: 'Target project ID for cross-project merge requests. Applies when creating.'
            },
            labels: {
              type: 'array',
              items: { type: 'string' },
              description: 'Label names. Replaces all existing labels.'
            },
            add_labels: {
              type: 'array',
              items: { type: 'string' },
              description: 'Label names to add. Applies when updating.'
            },
            remove_labels: {
              type: 'array',
              items: { type: 'string' },
              description: 'Label names to remove. Applies when updating.'
            },
            assignees: {
              type: 'array',
              items: { type: 'string' },
              description: 'Usernames to assign. Alternative to assignee_ids; provide one. ' \
                'Pass an empty array to remove all assignees.'
            },
            assignee_ids: {
              type: 'array',
              items: { type: 'integer' },
              description: 'User IDs to assign. Alternative to assignees; provide one.'
            },
            reviewers: {
              type: 'array',
              items: { type: 'string' },
              description: 'Usernames to request review from. Alternative to reviewer_ids; provide one. ' \
                'Pass an empty array to remove all reviewers.'
            },
            reviewer_ids: {
              type: 'array',
              items: { type: 'integer' },
              description: 'User IDs to request review from. Alternative to reviewers; provide one.'
            },
            milestone_id: {
              type: 'integer',
              description: 'Milestone ID to assign. On update, 0 removes the milestone.'
            },
            milestone: {
              type: 'string',
              description: 'Title of a project or ancestor-group milestone to assign. ' \
                'Mutually exclusive with milestone_id.'
            },
            remove_source_branch: {
              type: 'boolean',
              description: 'Remove the source branch when the merge request is merged.'
            },
            squash: {
              type: 'boolean',
              description: 'Squash commits into a single commit when merging.'
            },
            state_event: {
              type: 'string',
              enum: %w[close reopen],
              description: 'State transition to perform. Applies when updating.'
            },
            discussion_locked: {
              type: 'boolean',
              description: 'Lock the merge request discussion. Applies when updating.'
            },
            allow_collaboration: {
              type: 'boolean',
              description: 'Allow commits from members who can merge to the target branch. Applies when updating.'
            },
            todo_action: {
              type: 'string',
              enum: %w[mark_as_done],
              description: "mark_as_done marks the current user's to-dos as done. Applies when updating."
            }
          },
          required: ['project_id'],
          additionalProperties: false
        }
      )
    end

    it 'advertises only properties that reach a route allowlist or are handled in-service' do
      route_params = (
        ::API::Helpers::MergeRequestsHelpers.create_merge_request_mcp_params +
        ::API::Helpers::MergeRequestsHelpers.update_merge_request_mcp_params
      ).uniq

      forwarded = (service.input_schema[:properties].keys - described_class::TODO_PARAMS).map do |key|
        described_class::FORWARDED_KEY.fetch(key, key)
      end

      expect(forwarded - route_params).to be_empty
      expect(described_class::TODO_PARAMS - service.input_schema[:properties].keys).to be_empty
      expect(route_params & described_class::TODO_PARAMS).to be_empty
    end
  end

  describe '#execute' do
    let(:request) { nil }
    let(:access_token) { create(:personal_access_token, user: user) }
    let(:params) { { arguments: arguments } }
    let(:mock_response) do
      {
        content: [{ type: 'text', text: '{"iid":1,"state":"opened"}' }],
        structuredContent: { iid: 1, state: 'opened' },
        isError: false
      }
    end

    shared_context 'with a to-do caller on a public merge request' do |stub_rest: true|
      let_it_be(:project) { create(:project, :public) }
      let_it_be(:user) { create(:user, developer_of: project) }
      let_it_be(:merge_request) { create(:merge_request, source_project: project) }

      let(:todo_action) { 'mark_as_done' }
      let(:base_args) do
        { project_id: project.full_path, merge_request_iid: merge_request.iid, todo_action: todo_action }
      end

      before do
        service.set_cred(current_user: user, access_token: access_token)
        allow(update_tool).to receive(:execute) { mock_response.deep_dup } if stub_rest
      end

      def execute_with(arguments = {}, name: nil, **more)
        service.execute(request: request, params: { name: name, arguments: base_args.merge(arguments, more) }.compact)
      end
    end

    context 'when merge_request_iid is absent' do
      let(:arguments) do
        { project_id: 'group/project', title: 'Add feature', source_branch: 'feature', target_branch: 'master' }
      end

      it 'routes to the create tool and tags the response as a create', :aggregate_failures do
        expect(create_tool).to receive(:execute)
          .with(request: request, params: params, reject_unknown_arguments: false).and_return(mock_response)

        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:_meta]).to eq({
          operation: 'create',
          tool: 'create_merge_request',
          aggregator: 'save_merge_request'
        })
        expect(result[:content].first[:text]).to include('Merge request created successfully via save_merge_request')
        expect(result[:dispatch]).to eq(tool_name: 'create_merge_request')
      end

      it 'passes project_id to the REST route as id', :aggregate_failures do
        allow(create_tool).to receive(:execute).and_return(mock_response)

        service.execute(request: request, params: params)

        expect(params[:arguments]).to include(id: 'group/project')
        expect(params[:arguments]).not_to have_key(:project_id)
      end
    end

    context 'when merge_request_iid is present' do
      let(:arguments) { { project_id: 'group/project', merge_request_iid: 42, title: 'Updated title' } }

      it 'routes to the update tool and tags the response as an update', :aggregate_failures do
        expect(update_tool).to receive(:execute)
          .with(request: request, params: params, reject_unknown_arguments: false).and_return(mock_response)

        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:_meta]).to eq({
          operation: 'update',
          tool: 'update_merge_request',
          aggregator: 'save_merge_request'
        })
        expect(result[:content].first[:text]).to include('Merge request updated successfully via save_merge_request')
        expect(result[:dispatch]).to eq(tool_name: 'update_merge_request')
      end
    end

    context 'when an update sets milestone_id to 0' do
      let(:arguments) { { project_id: 'group/project', merge_request_iid: 42, milestone_id: 0 } }

      it 'forwards it, because the REST API removes the milestone for 0' do
        allow(update_tool).to receive(:execute).and_return(mock_response)

        service.execute(request: request, params: params)

        expect(params[:arguments]).to include(milestone_id: 0)
      end
    end

    context 'with assignees and reviewers as usernames' do
      let_it_be(:alice) { create(:user) }
      let_it_be(:bob) { create(:user) }

      let(:arguments) do
        { project_id: 'group/project', merge_request_iid: 7, assignees: [alice.username], reviewers: [bob.username] }
      end

      it 'resolves usernames to ids before the REST call', :aggregate_failures do
        allow(update_tool).to receive(:execute).and_return(mock_response)

        service.execute(request: request, params: params)

        expect(params[:arguments]).to include(assignee_ids: [alice.id], reviewer_ids: [bob.id])
        expect(params[:arguments]).not_to have_key(:assignees)
        expect(params[:arguments]).not_to have_key(:reviewers)
      end

      context 'when a username does not exist' do
        let(:arguments) { { project_id: 'group/project', merge_request_iid: 7, assignees: ['ghost'] } }

        it 'returns a generic error that does not name the username', :aggregate_failures do
          result = service.execute(request: request, params: params)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to include('One or more usernames could not be resolved')
          expect(result[:content].first[:text]).not_to include('ghost')
        end
      end
    end

    context 'when update-only fields are given without merge_request_iid' do
      let(:arguments) do
        { project_id: 'group/project', title: 'x', source_branch: 'y', state_event: 'close' }
      end

      it 'refuses to create rather than dropping the fields', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('These fields only apply when updating: state_event')
      end
    end

    context 'when to-do params are given without merge_request_iid' do
      create_args = { project_id: 'group/project', title: 'x', source_branch: 'y', target_branch: 'z' }

      [
        [{ todo_action: 'mark_as_done' }, 'todo_action', nil],
        [{ todo_action: 'mark_as_done' }, 'todo_action', 'create_merge_request']
      ].each do |todo_args, fields, name|
        context "with #{todo_args.keys.join(' and ')}#{" via the #{name} alias" if name}" do
          let(:params) { { name: name, arguments: create_args.merge(todo_args) }.compact }

          it "rejects #{fields} with the update-only guard and never creates", :aggregate_failures do
            expect(create_tool).not_to receive(:execute)
            expect(update_tool).not_to receive(:execute)

            result = service.execute(request: request, params: params)

            expect(result[:isError]).to be true
            expect(result[:content].first[:text]).to include(
              "These fields only apply when updating: #{fields}. " \
                'Provide merge_request_iid to update, or remove them to create a merge request.'
            )
          end
        end
      end
    end

    context 'when to-do params fail validation on update' do
      update_args = { project_id: 'group/project', merge_request_iid: 42 }

      [
        [{ todo_action: 'restore' },
          "Validation error: Invalid todo_action: 'restore'. Must be one of: mark_as_done"]
      ].each do |todo_args, message|
        context "with #{todo_args.inspect}" do
          let(:arguments) { update_args.merge(todo_args) }

          it "returns exactly '#{message}' and never calls the REST update", :aggregate_failures do
            expect(update_tool).not_to receive(:execute)
            expect(create_tool).not_to receive(:execute)

            result = service.execute(request: request, params: params)

            expect(result[:isError]).to be true
            expect(result[:content].first[:text]).to eq(message)
          end
        end
      end
    end

    context "when the caller's to-do belongs to a different target" do
      include_context 'with a to-do caller on a public merge request'

      let_it_be(:mr_todo) { create(:todo, :pending, user: user, project: project, target: merge_request) }

      %w[Issue WorkItem].each do |target_type|
        context "when a #{target_type} to-do shares the merge request's numeric id" do
          # Deliberately dangling: the filter must compare target_type/target_id, never load the target.
          let!(:colliding_todo) do
            create(:todo, :pending, user: user, project: project, target: nil,
              target_type: target_type, target_id: merge_request.id)
          end

          it 'leaves it untouched when marking all, and counts only merge request to-dos', :aggregate_failures do
            result = execute_with

            expect(result[:isError]).to be false
            expect(result[:structuredContent][:todos_updated]).to eq(1)
            expect(mr_todo.reload).to be_done
            expect(colliding_todo.reload).to be_pending
          end
        end
      end
    end

    context "when marking the caller's own to-dos as done" do
      include_context 'with a to-do caller on a public merge request'

      let_it_be(:other_user) { create(:user, developer_of: project) }
      let_it_be(:other_merge_request) { create(:merge_request, :unique_branches, source_project: project) }

      def own_pending_todo(target = merge_request, **attrs)
        create(:todo, :pending, user: user, project: project, target: target, **attrs)
      end

      it 'skips a snoozed to-do because the finder excludes snoozed', :aggregate_failures do
        snoozed = own_pending_todo(snoozed_until: 1.day.from_now)

        all = execute_with

        expect(all[:structuredContent][:todos_updated]).to eq(0)
        expect(snoozed.reload).to be_pending
      end

      it "marks all of the caller's pending to-dos on this merge request only", :aggregate_failures do
        mine = [own_pending_todo, own_pending_todo(action: Todo::REVIEW_REQUESTED)]
        on_other_mr = own_pending_todo(other_merge_request)
        others = create(:todo, :pending, user: other_user, project: project, target: merge_request)

        result = execute_with

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:todos_updated]).to eq(2)
        expect(mine.map(&:reload)).to all(be_done)
        expect(on_other_mr.reload).to be_pending
        expect(others.reload).to be_pending
      end
    end

    context 'when reporting a to-do action' do
      include_context 'with a to-do caller on a public merge request', stub_rest: false

      let!(:todo) { create(:todo, :pending, user: user, project: project, target: merge_request) }

      context 'when only to-do params are given' do
        let(:action_text) { 'To-dos updated via save_merge_request: 1. ' }

        it 'skips the REST update and returns the merge request with the to-do count', :aggregate_failures do
          expect(update_tool).not_to receive(:execute)

          result = execute_with
          text = result[:content].first[:text]

          expect(result[:isError]).to be false
          expect(result[:content].size).to eq(1)
          expect(text).to start_with(action_text)
          expect(Gitlab::Json.safe_parse(text.delete_prefix(action_text))['iid']).to eq(merge_request.iid)
          expect(result[:structuredContent]).to include(
            todos_updated: 1,
            _meta: { operation: 'update', tool: 'update_merge_request', aggregator: 'save_merge_request' }
          )
          expect(todo.reload).to be_done
        end

        it 'records the update tool as the dispatched sub-tool' do
          expect(execute_with[:dispatch]).to eq(tool_name: 'update_merge_request')
        end

        it 'returns the same full merge request entity as the REST update', :aggregate_failures do
          data = execute_with[:structuredContent].with_indifferent_access

          expect(data).to include(iid: merge_request.iid)
          expect(data).to include(:diff_refs, :changes_count)
          expect(data.dig(:user, :can_merge)).to be_in([true, false])
        end

        it 'does not report the to-do params as ignored' do
          expect(execute_with[:content].first[:text]).not_to include('Ignored params')
        end
      end

      context 'when to-do params come with other update fields' do
        before do
          allow(update_tool).to receive(:execute) { mock_response.deep_dup }
        end

        it 'does not report the to-do params as ignored' do
          expect(execute_with(title: 'x')[:content].first[:text]).not_to include('Ignored params')
        end
      end

      it 'still reports success when logging fails after the to-do was applied', :aggregate_failures do
        logger = Gitlab::Mcp::Logger.build
        allow(Gitlab::Mcp::Logger).to receive(:build).and_return(logger)
        allow(logger).to receive(:conditional_info).and_raise(StandardError, 'log sink down')
        allow(Gitlab::ErrorTracking).to receive(:track_exception)

        result = execute_with

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:todos_updated]).to eq(1)
        expect(todo.reload).to be_done
        expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
          an_instance_of(StandardError), merge_request_id: merge_request.id, todo_action: 'mark_as_done'
        )
      end

      it 'logs the resolved to-do ids even with expanded logging off' do
        logger = Gitlab::Mcp::Logger.build
        allow(Gitlab::Mcp::Logger).to receive(:build).and_return(logger)
        allow(logger).to receive(:info)

        execute_with

        expect(logger).to have_received(:info).with(
          hash_including(merge_request_id: merge_request.id, todo_action: 'mark_as_done', todo_ids: [todo.id])
        )
      end
    end

    context 'when to-do params are combined with other update fields' do
      include_context 'with a to-do caller on a public merge request', stub_rest: false

      let(:combined_args) { base_args.merge(title: 'New title') }
      let!(:todo) { create(:todo, :pending, user: user, project: project, target: merge_request) }

      it 'does not call REST when the merge request cannot be resolved', :aggregate_failures do
        expect(update_tool).not_to receive(:execute)

        result = execute_with(combined_args.merge(merge_request_iid: non_existing_record_iid))

        expect(result[:content].first[:text]).to eq('Tool execution failed: Merge request not found or inaccessible')
        expect(todo.reload).to be_pending
      end

      it 'returns the REST error without touching the to-do', :aggregate_failures do
        allow(update_tool).to receive(:execute).and_return(Mcp::Tools::Base::Response.error('403 Forbidden'))

        result = execute_with(combined_args)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('403 Forbidden')
        expect(result.dig(:structuredContent, :todos_updated)).to be_nil
        expect(todo.reload).to be_pending
      end

      it 'updates via REST first, then applies the to-do and reports both', :aggregate_failures do
        expect(update_tool).to receive(:execute) do
          expect(todo.reload).to be_pending
          mock_response.deep_dup
        end

        result = execute_with(combined_args)

        expect(result[:isError]).to be false
        expect(result[:content].first[:text]).to start_with(
          'Merge request updated successfully via save_merge_request. To-dos updated: 1. {'
        )
        expect(result[:structuredContent][:todos_updated]).to eq(1)
        expect(todo.reload).to be_done
      end

      { 'mark_as_done' => :resolve_todos }.each do |action, failing_method|
        context "when the #{action} step raises" do
          before do
            allow_next_instance_of(TodoService) do |todo_service|
              allow(todo_service).to receive(failing_method)
                .and_raise(ActiveRecord::StatementInvalid, 'secret SQL detail')
            end
            allow(Gitlab::ErrorTracking).to receive(:track_exception)
          end

          it 'reports the fixed partial-failure message after a REST update', :aggregate_failures do
            allow(update_tool).to receive(:execute) { mock_response.deep_dup }

            result = execute_with(combined_args.merge(todo_action: action))

            expect(result[:isError]).to be true
            expect(result[:content].first[:text]).to eq('Merge request updated, but the to-do action failed.')
            expect(result[:dispatch]).to eq(tool_name: 'update_merge_request')
            expect(result.to_s).not_to include('secret SQL detail')
            expect(todo.reload).to be_pending
            expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
              an_instance_of(ActiveRecord::StatementInvalid),
              merge_request_id: merge_request.id, todo_action: action
            )
          end

          it 'reports a fixed to-do failure message on a to-do-only call', :aggregate_failures do
            expect(update_tool).not_to receive(:execute)

            result = execute_with(combined_args.except(:title).merge(todo_action: action))

            expect(result[:isError]).to be true
            expect(result[:content].first[:text]).to eq('The to-do action failed.')
            expect(result[:dispatch]).to eq(tool_name: 'update_merge_request')
            expect(result.to_s).not_to include('secret SQL detail')
            expect(todo.reload).to be_pending
            expect(Gitlab::ErrorTracking).to have_received(:track_exception).with(
              an_instance_of(ActiveRecord::StatementInvalid),
              merge_request_id: merge_request.id, todo_action: action
            )
          end
        end
      end

      it 'handles to-do params through the update_merge_request alias', :aggregate_failures do
        allow(update_tool).to receive(:execute) { mock_response.deep_dup }

        result = execute_with(combined_args, name: 'update_merge_request')

        expect(result[:isError]).to be false
        expect(result[:structuredContent][:todos_updated]).to eq(1)
        expect(todo.reload).to be_done
      end
    end

    context 'when authorizing the access token for a to-do action' do
      include_context 'with a to-do caller on a public merge request'

      let(:todo_args) { base_args.except(:todo_action) }
      let!(:todo) { create(:todo, :pending, user: user, project: project, target: merge_request) }

      def granular_pat(boundary, *permissions)
        names = permissions.map { |permission| ::Authz::PermissionGroups::Assignable.for_permission(permission).first.name }
        create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary), permissions: names)
      end

      def execute_with_token(token, arguments)
        service.set_cred(current_user: user, access_token: token)
        service.execute(request: request, params: { arguments: todo_args.merge(arguments) })
      end

      def denial_for(permission)
        ::Authz::Tokens::AuthorizeGranularScopesService.permission_labels([permission])
      end

      shared_examples 'a denied to-do action' do |permission|
        it 'is denied, names the missing permission, and changes nothing', :aggregate_failures do
          expect(update_tool).not_to receive(:execute)

          result = execute_with_token(token, arguments)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to start_with('Tool execution failed: Access denied:')
          expect(result[:content].first[:text]).to include(denial_for(permission))
          expect(todo.reload).to be_pending
          expect(Todo.for_user(user).for_target(merge_request.id).where(action: Todo::MARKED).count).to eq(0)
        end
      end

      context 'with mark_as_done' do
        let(:arguments) { { todo_action: 'mark_as_done' } }

        context 'when a fine-grained token lacks update_todo' do
          let(:token) { granular_pat(:user, :execute_mcp_tool) }

          it_behaves_like 'a denied to-do action', :update_todo

          context 'when combined with other update fields' do
            let(:arguments) { { todo_action: 'mark_as_done', title: 'New title' } }

            it_behaves_like 'a denied to-do action', :update_todo
          end
        end

        it 'is allowed for a fine-grained token with update_todo on the user', :aggregate_failures do
          result = execute_with_token(granular_pat(:user, :update_todo), arguments)

          expect(result[:isError]).to be false
          expect(todo.reload).to be_done
        end

        it 'returns the merge request as an anonymous user sees it, like the REST read route' do
          expect(::API::Entities::MergeRequest).to receive(:represent)
            .with(merge_request, hash_including(current_user: nil)).and_call_original

          execute_with_token(granular_pat(:user, :update_todo), arguments)
        end

        it 'returns not found when an anonymous user cannot read the merge request', :aggregate_failures do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(nil, :read_merge_request, merge_request).and_return(false)

          result = execute_with_token(granular_pat(:user, :update_todo), arguments)

          expect(result[:content].first[:text]).to eq('Tool execution failed: Merge request not found or inaccessible')
          expect(todo.reload).to be_pending
        end
      end

      context 'when the merge requests are not public' do
        let_it_be(:project) { create(:project, :private) }
        let_it_be(:user) { create(:user, developer_of: project) }
        let_it_be(:merge_request) { create(:merge_request, source_project: project) }

        let(:arguments) { { todo_action: 'mark_as_done' } }

        def read_and_update_pat
          names = %i[execute_mcp_tool update_todo read_merge_request].map do |permission|
            ::Authz::PermissionGroups::Assignable.for_permission(permission).first.name
          end
          create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(:user), permissions: names.first(2),
            additional_scopes: [{ boundary: ::Authz::Boundary.for(project), permissions: names.last(1) }])
        end

        context 'when a fine-grained token lacks read_merge_request' do
          let(:token) { granular_pat(:user, :update_todo) }

          it_behaves_like 'a denied to-do action', :read_merge_request

          it 'leaves combined calls to the REST update route', :aggregate_failures do
            expect(update_tool).to receive(:execute) { mock_response.deep_dup }

            result = execute_with_token(token, todo_action: 'mark_as_done', title: 'New title')

            expect(result[:isError]).to be false
            expect(todo.reload).to be_done
          end
        end

        it 'is allowed and reads as the user with read_merge_request on the project', :aggregate_failures do
          expect(::API::Entities::MergeRequest).to receive(:represent)
            .with(merge_request, hash_including(current_user: user)).and_call_original

          result = execute_with_token(read_and_update_pat, arguments)

          expect(result[:isError]).to be false
          expect(result[:structuredContent]['iid']).to eq(merge_request.iid)
          expect(todo.reload).to be_done
        end
      end

      context 'when the merge requests are internal' do
        let_it_be(:project) { create(:project, :internal) }
        let_it_be(:user) { create(:user, developer_of: project) }
        let_it_be(:merge_request) { create(:merge_request, source_project: project) }

        let(:token) { granular_pat(:user, :update_todo) }
        let(:arguments) { { todo_action: 'mark_as_done' } }

        it_behaves_like 'a denied to-do action', :read_merge_request
      end

      it 'is denied without an access token', :aggregate_failures do
        expect(update_tool).not_to receive(:execute)

        result = execute_with_token(nil, todo_action: 'mark_as_done')

        expect(result[:content].first[:text]).to eq('Tool execution failed: Merge request not found or inaccessible')
        expect(todo.reload).to be_pending
      end

      it 'is unaffected for a token without fine-grained permissions', :aggregate_failures do
        expect(::API::Entities::MergeRequest).to receive(:represent)
          .with(merge_request, hash_including(current_user: user)).and_call_original

        result = execute_with_token(create(:personal_access_token, user: user), todo_action: 'mark_as_done')

        expect(result[:isError]).to be false
        expect(todo.reload).to be_done
      end
    end

    context 'when resolving the merge request for a to-do action' do
      let_it_be(:user) { create(:user) }

      let(:not_found) { 'Tool execution failed: Merge request not found or inaccessible' }

      before do
        service.set_cred(current_user: user, access_token: access_token)
        allow(update_tool).to receive(:execute) { mock_response.deep_dup }
      end

      def execute_for(project, iid)
        service.execute(
          request: request,
          params: { arguments: { project_id: project.full_path, merge_request_iid: iid, todo_action: 'mark_as_done' } }
        )
      end

      shared_examples 'a merge request the caller cannot reach' do
        it "returns the uniform not-found error and leaves the caller's to-do pending", :aggregate_failures do
          stale_todo = create(:todo, :pending, user: user, project: merge_request.project, target: merge_request)

          expect(update_tool).not_to receive(:execute)

          result = execute_for(merge_request.project, merge_request.iid)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to eq(not_found)
          expect(stale_todo.reload).to be_pending
        end
      end

      context 'when the merge request iid does not exist' do
        let_it_be(:project) { create(:project, :public, developers: [user]) }

        it 'returns the uniform not-found error without calling REST', :aggregate_failures do
          expect(update_tool).not_to receive(:execute)

          expect(execute_for(project, non_existing_record_iid)[:content].first[:text]).to eq(not_found)
        end
      end

      context "when the iid only exists in a different project's merge requests" do
        # Both projects are readable, so only project scoping can produce not_found.
        let_it_be(:requested_project) { create(:project, :public) }
        let_it_be(:other_project) { create(:project, :public) }
        let_it_be(:requested_mr) { create(:merge_request, source_project: requested_project) }
        let_it_be(:other_mrs) { create_list(:merge_request, 2, :unique_branches, source_project: other_project) }

        it 'does not resolve it through the other project and leaves that to-do pending', :aggregate_failures do
          target = other_mrs.max_by(&:iid)
          other_todo = create(:todo, :pending, user: user, project: other_project, target: target)

          expect(target.iid).to be > requested_mr.iid
          expect(update_tool).not_to receive(:execute)

          expect(execute_for(requested_project, target.iid)[:content].first[:text]).to eq(not_found)
          expect(other_todo.reload).to be_pending
        end
      end

      context 'when the project is private and the caller is not a member' do
        let_it_be(:merge_request) { create(:merge_request, source_project: create(:project, :private)) }

        it_behaves_like 'a merge request the caller cannot reach'
      end

      context 'when merge requests are visible to project members only' do
        let_it_be(:merge_request) do
          create(:merge_request, source_project: create(:project, :public, :merge_requests_private))
        end

        it_behaves_like 'a merge request the caller cannot reach'
      end

      context 'when merge requests were disabled after the merge request was created' do
        let_it_be(:merge_request) do
          create(:merge_request, source_project: create(:project, :public)).tap do |mr|
            mr.project.project_feature.update!(merge_requests_access_level: ProjectFeature::DISABLED)
          end
        end

        it_behaves_like 'a merge request the caller cannot reach'
      end

      context 'when the merge request is hidden because its author is banned' do
        let_it_be(:merge_request) do
          create(:merge_request, source_project: create(:project, :public), author: create(:user, :banned))
        end

        it_behaves_like 'a merge request the caller cannot reach'
      end

      context 'when project_id is a numeric id' do
        let_it_be(:merge_request) { create(:merge_request, source_project: create(:project, :public)) }

        it 'resolves the merge request from the raw project_id', :aggregate_failures do
          own_todo = create(:todo, :pending, user: user, project: merge_request.project, target: merge_request)

          result = service.execute(
            request: request,
            params: { arguments: { project_id: merge_request.project.id.to_s,
                                   merge_request_iid: merge_request.iid, todo_action: 'mark_as_done' } }
          )

          expect(result[:isError]).to be false
          expect(result[:structuredContent][:todos_updated]).to eq(1)
          expect(own_todo.reload).to be_done
        end
      end

      context 'when current_user is not set' do
        let_it_be(:project) { create(:project, :public) }
        let_it_be(:merge_request) { create(:merge_request, source_project: project) }

        before do
          service.set_cred(current_user: nil)
        end

        it 'fails the to-do call without calling REST', :aggregate_failures do
          expect(update_tool).not_to receive(:execute)

          result = execute_for(project, merge_request.iid)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text])
            .to eq('Tool execution failed: save_merge_request: current_user is not set')
        end

        it 'still forwards an update without to-do params to REST' do
          expect(update_tool).to receive(:execute).and_return(mock_response)

          service.execute(
            request: request,
            params: { arguments: { project_id: project.full_path, merge_request_iid: merge_request.iid, title: 'x' } }
          )
        end
      end
    end

    context 'when invoked via the update_merge_request alias' do
      context 'without merge_request_iid' do
        let(:params) { { name: 'update_merge_request', arguments: arguments } }
        let(:arguments) do
          { project_id: 'group/project', title: 'x', source_branch: 'y', target_branch: 'z' }
        end

        it 'refuses to create rather than dispatching to create', :aggregate_failures do
          expect(create_tool).not_to receive(:execute)

          result = service.execute(request: request, params: params)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to include('update_merge_request requires merge_request_iid')
        end
      end

      context 'with merge_request_iid' do
        let(:params) { { name: 'update_merge_request', arguments: arguments } }
        let(:arguments) { { project_id: 'group/project', merge_request_iid: 5, title: 'x' } }

        it 'routes to the update tool' do
          expect(update_tool).to receive(:execute)
            .with(request: request, params: params, reject_unknown_arguments: false).and_return(mock_response)

          service.execute(request: request, params: params)
        end
      end
    end

    context 'when invoked via the create_merge_request alias' do
      context 'without merge_request_iid' do
        let(:params) { { name: 'create_merge_request', arguments: arguments } }
        let(:arguments) do
          { project_id: 'group/project', title: 'x', source_branch: 'y', target_branch: 'z' }
        end

        it 'routes to the create tool' do
          expect(create_tool).to receive(:execute)
            .with(request: request, params: params, reject_unknown_arguments: false).and_return(mock_response)

          service.execute(request: request, params: params)
        end
      end

      context 'with merge_request_iid' do
        let(:params) { { name: 'create_merge_request', arguments: arguments } }
        let(:arguments) { { project_id: 'group/project', merge_request_iid: 5, title: 'x' } }

        it 'refuses to update rather than dispatching to update', :aggregate_failures do
          expect(update_tool).not_to receive(:execute)

          result = service.execute(request: request, params: params)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to include('create_merge_request does not accept merge_request_iid')
        end
      end
    end

    context 'when an update includes create-only params' do
      let(:arguments) { { project_id: 'group/project', merge_request_iid: 9, title: 'x', source_branch: 'feature' } }

      it 'notes the ignored params in the response text' do
        allow(update_tool).to receive(:execute).and_return(mock_response)

        result = service.execute(request: request, params: params)

        expect(result[:content].first[:text]).to include('Ignored params not valid for update: source_branch')
      end
    end

    context 'when assignee_ids are passed instead of usernames' do
      let(:arguments) { { project_id: 'group/project', merge_request_iid: 7, assignee_ids: [1, 2] } }

      it 'forwards them unchanged for backward compatibility' do
        allow(update_tool).to receive(:execute).and_return(mock_response)

        service.execute(request: request, params: params)

        expect(params[:arguments]).to include(assignee_ids: [1, 2])
      end
    end

    context 'when both assignees and assignee_ids are given' do
      let(:arguments) do
        { project_id: 'group/project', merge_request_iid: 7, assignees: ['alice'], assignee_ids: [1] }
      end

      it 'rejects the ambiguous input', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('Provide assignees or assignee_ids, not both')
      end
    end

    context 'when creating without the required title and source_branch' do
      let(:arguments) { { project_id: 'group/project', target_branch: 'master' } }

      it 'returns a validation error instead of guessing the operation', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('Validation error: Cannot determine operation')
      end
    end

    context 'when creating without target_branch' do
      let(:arguments) { { project_id: 'group/project', title: 'x', source_branch: 'feature' } }

      it 'requires target_branch rather than deferring to a downstream REST error', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text]).to include('target_branch')
      end
    end

    context 'with string-keyed arguments as delivered over MCP transport' do
      let(:params) { { arguments: arguments.with_indifferent_access } }

      context 'when update-only fields are given without merge_request_iid' do
        let(:arguments) do
          { 'project_id' => 'group/project', 'title' => 'x', 'source_branch' => 'y',
            'target_branch' => 'z', 'state_event' => 'close' }
        end

        it 'still fires the guard rather than silently creating', :aggregate_failures do
          expect(create_tool).not_to receive(:execute)

          result = service.execute(request: request, params: params)

          expect(result[:isError]).to be true
          expect(result[:content].first[:text]).to include('These fields only apply when updating: state_event')
        end
      end

      string_project = { 'project_id' => 'group/project' }

      [
        ['todo_action is given without merge_request_iid', :create_tool,
          { 'title' => 'x', 'source_branch' => 'y', 'target_branch' => 'z', 'todo_action' => 'mark_as_done' },
          :include, 'These fields only apply when updating: todo_action.']
      ].each do |situation, untouched_tool, todo_args, match, message|
        context "when #{situation}" do
          let(:arguments) { string_project.merge(todo_args) }

          it "rejects it before calling the #{untouched_tool.to_s.delete_suffix('_tool')} tool", :aggregate_failures do
            expect(public_send(untouched_tool)).not_to receive(:execute)

            result = service.execute(request: request, params: params)

            expect(result[:isError]).to be true
            expect(result[:content].first[:text]).to public_send(match, message)
          end
        end
      end

      context 'when a valid create is requested' do
        let(:arguments) do
          { 'project_id' => 'group/project', 'title' => 'Add feature',
            'source_branch' => 'feature', 'target_branch' => 'master' }
        end

        it 'creates without reporting valid params as ignored', :aggregate_failures do
          allow(create_tool).to receive(:execute).and_return(mock_response)

          result = service.execute(request: request, params: params)

          expect(result[:isError]).to be false
          expect(result[:content].first[:text]).not_to include('Ignored params')
        end
      end

      context 'when an update includes create-only params' do
        let(:arguments) do
          { 'project_id' => 'group/project', 'merge_request_iid' => 9,
            'title' => 'x', 'source_branch' => 'feature' }
        end

        it 'reports only the create-only param as ignored', :aggregate_failures do
          allow(update_tool).to receive(:execute).and_return(mock_response)

          result = service.execute(request: request, params: params)

          expect(result[:content].first[:text]).to include('Ignored params not valid for update: source_branch')
          expect(result[:content].first[:text]).not_to include('project_id')
        end
      end
    end

    context 'when the matching tool is not registered' do
      let(:arguments) { { project_id: 'group/project', merge_request_iid: 42, title: 'Updated title' } }
      let(:service) { described_class.new(tools: []) }

      it 'returns a tool-not-found error', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be true
        expect(result[:content].first[:text])
          .to eq("Tool execution failed: save_merge_request is not available on this GitLab " \
            "instance due to a server configuration problem.")
      end
    end
  end

  describe '#governed_containers' do
    let_it_be(:source_project) { create(:project) }
    let_it_be(:target_project) { create(:project) }

    it 'governs by the target project as well as the source' do
      arguments = { project_id: source_project.full_path, target_project_id: target_project.id }
        .with_indifferent_access

      expect(service.governed_containers(arguments).containers)
        .to contain_exactly(source_project, target_project)
    end

    it 'governs by the source alone when the target resolves to nothing' do
      arguments = { project_id: source_project.full_path, target_project_id: non_existing_record_id }
        .with_indifferent_access

      expect(service.governed_containers(arguments).containers).to eq([source_project])
    end

    it 'governs a hidden target project, which the merge request build service still finds' do
      hidden_target = create(:project, :hidden)
      arguments = { project_id: source_project.full_path, target_project_id: hidden_target.id }
        .with_indifferent_access

      expect(service.governed_containers(arguments).containers).to contain_exactly(source_project, hidden_target)
    end

    it 'governs by the source project alone when no target is given' do
      arguments = { project_id: source_project.full_path }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to eq([source_project])
    end

    it 'governs by the target project alone when no source project is given' do
      arguments = { target_project_id: target_project.id }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to eq([target_project])
    end
  end
end
