# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Notes::SaveNoteTool, feature_category: :mcp_server do
  let(:not_found_error) { ::Mcp::Tools::Concerns::ResourceFinder::ResourceNotFoundError }

  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:merge_request) { create(:merge_request, :skip_diff_creation, source_project: project) }
  let_it_be(:work_item) { create(:work_item, :issue, project: project, iid: 42) }
  let_it_be(:mr_discussion, freeze: false) do
    create(:discussion_note_on_merge_request, project: project, noteable: merge_request).discussion
  end

  let_it_be_with_reload(:work_item_discussion) do
    create(:discussion_note_on_issue, project: project, noteable: work_item).discussion
  end

  let(:params) { { project_id: project.id.to_s, merge_request_iid: merge_request.iid, body: 'Test comment' } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before_all do
    project.add_developer(user)
  end

  describe 'resolvable comments' do
    let(:params) do
      { method: 'create_note', project_id: project.id.to_s,
        merge_request_iid: merge_request.iid, body: 'Review finding', resolvable: true, internal: true }
    end

    it 'creates an internal resolvable discussion through GraphQL', :aggregate_failures do
      result = tool.execute

      expect(result[:isError]).to be(false)
      note = merge_request.notes.order(:id).last
      expect(note).to be_a(DiscussionNote)
      expect(note).to be_resolvable
      expect(merge_request.unresolved_notes).to include(note)
      expect(note).not_to be_resolved
      expect(note).to be_internal
      expect(result[:structuredContent]['note']['resolvable']).to be(true)
    end

    it 'rejects quick actions before mutation execution' do
      params[:body] = '/merge'

      expect { tool.build_variables }
        .to raise_error(ArgumentError, 'Quick actions (commands starting with /) are not allowed in note body')
    end

    it 'returns mutation validation errors without creating a note', :aggregate_failures do
      params[:body] = ''
      result = nil

      expect(tool.graphql_operation).to include('createDiscussion(input: $input)')
      expect { result = tool.execute }.not_to change { merge_request.notes.count }
      expect(result[:isError]).to be(true)
    end

    context 'when omitted' do
      before do
        params.delete(:resolvable)
      end

      it 'keeps the existing response', :aggregate_failures do
        expect(tool.graphql_operation).to include('createNote(input: $input)')
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]['note']).not_to have_key('resolvable')
      end
    end

    context 'when false' do
      before do
        params[:resolvable] = false
      end

      it 'keeps plain comment creation', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(merge_request.notes.order(:id).last).not_to be_resolvable
        expect(result[:structuredContent]['note']).not_to have_key('resolvable')
      end
    end

    context 'on a work item' do
      let(:params) do
        { method: 'create_note', project_id: project.id.to_s,
          work_item_iid: work_item.iid, body: 'Finding', resolvable: true }
      end

      it 'permits a plain comment when false', :aggregate_failures do
        params[:resolvable] = false
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]['note']).not_to have_key('resolvable')
      end

      it 'rejects the request before creating a note' do
        expect { tool.build_variables }
          .to raise_error(ArgumentError, 'resolvable: true is only supported for merge requests')
      end
    end
  end

  describe 'versioning' do
    it 'registers version 0.1.0' do
      expect(tool.version).to eq('0.1.0')
    end

    it 'has correct operation name for version 0.1.0' do
      expect(tool.operation_name).to eq('createNote')
    end

    it 'has correct GraphQL operation for version 0.1.0' do
      operation = tool.graphql_operation

      expect(operation).to include('mutation createNote')
      expect(operation).to include('createNote(input: $input)')
    end

    context 'with method resolve_discussion' do
      let(:params) { { method: 'resolve_discussion' } }

      it 'selects the discussionToggleResolve operation', :aggregate_failures do
        expect(tool.operation_name).to eq('discussionToggleResolve')
        expect(tool.graphql_operation).to include('mutation discussionToggleResolve')
      end
    end
  end

  describe '#build_variables' do
    context 'with quick actions validation' do
      using RSpec::Parameterized::TableSyntax

      where(:body_text, :should_raise) do
        [
          ['/merge', true],
          ['/close', true],
          ["This is a comment\n/assign @user\nMore text", true],
          ['  /approve', true],
          ['This is a comment with /slash in the middle', false]
        ]
      end

      with_them do
        let(:params) do
          { project_id: project.id.to_s, merge_request_iid: merge_request.iid, body: body_text }
        end

        it 'validates quick actions correctly' do
          if should_raise
            expect { tool.build_variables }
              .to raise_error(ArgumentError, 'Quick actions (commands starting with /) are not allowed in note body')
          else
            expect { tool.build_variables }.not_to raise_error
          end
        end
      end
    end

    context 'with method reply_discussion' do
      let(:params) do
        {
          method: 'reply_discussion',
          project_id: project.id.to_s,
          work_item_iid: work_item.iid,
          body: 'Reply comment',
          discussion_id: work_item_discussion.id
        }
      end

      it 'expands a bare discussion id into a global ID' do
        expect(tool.build_variables[:input][:discussionId]).to eq(work_item_discussion.to_global_id.to_s)
      end
    end

    context 'with method resolve_discussion' do
      let(:params) do
        {
          method: 'resolve_discussion',
          project_id: project.id.to_s,
          work_item_iid: work_item.iid,
          discussion_id: 'c' * 40,
          resolved: false
        }
      end

      it 'builds a DiscussionToggleResolve input from a bare discussion id' do
        expect(tool.build_variables).to eq(
          input: { id: "gid://gitlab/Discussion/#{'c' * 40}", resolve: false }
        )
      end

      it 'passes a global ID through unchanged' do
        params[:discussion_id] = work_item_discussion.to_global_id.to_s

        expect(tool.build_variables[:input][:id]).to eq(work_item_discussion.to_global_id.to_s)
      end
    end

    context 'when neither url nor an iid is provided' do
      let(:params) { { project_id: project.id.to_s, body: 'Test comment' } }

      it 'raises ArgumentError' do
        expect { tool.build_variables }.to raise_error(
          ArgumentError,
          'Provide url, or merge_request_iid with project_id, or work_item_iid with project_id or group_id'
        )
      end
    end

    context 'when both merge_request_iid and work_item_iid are provided' do
      let(:params) do
        {
          project_id: project.id.to_s,
          merge_request_iid: merge_request.iid,
          work_item_iid: work_item.iid,
          body: 'Test comment'
        }
      end

      it 'raises ArgumentError' do
        expect { tool.build_variables }
          .to raise_error(ArgumentError, 'Provide only one of merge_request_iid or work_item_iid')
      end
    end

    context 'with a merge request target' do
      it 'builds variables with the merge request global ID and body' do
        variables = tool.build_variables

        expect(variables[:input]).to include(
          noteableId: merge_request.to_global_id.to_s,
          body: 'Test comment'
        )
      end

      it 'includes discussion_id when provided' do
        params[:discussion_id] = mr_discussion.to_global_id.to_s
        variables = tool.build_variables

        expect(variables[:input][:discussionId]).to eq(mr_discussion.to_global_id.to_s)
      end

      it 'resolves the merge request from a URL' do
        params.delete(:merge_request_iid)
        params[:url] = Gitlab::UrlBuilder.build(merge_request)
        variables = tool.build_variables

        expect(variables[:input][:noteableId]).to eq(merge_request.to_global_id.to_s)
      end

      context 'when the url is neither a merge request nor a work item url' do
        let(:params) { { url: "https://gitlab.com/#{project.full_path}/-/wikis/home", body: 'Test comment' } }

        it 'raises an ArgumentError listing the accepted url formats' do
          expect { tool.build_variables }.to raise_error(
            ArgumentError,
            'URL must be a merge request URL (.../-/merge_requests/<iid>), a work item URL ' \
              '(.../-/work_items/<iid>), an issue URL (.../-/issues/<iid>, project-scoped), or an epic URL ' \
              '(.../groups/<full_path>/-/epics/<iid>, group-scoped)'
          )
        end
      end

      context 'when merge_request_iid is provided without project_id' do
        let(:params) { { merge_request_iid: merge_request.iid, body: 'Test comment' } }

        it 'raises ArgumentError' do
          expect { tool.build_variables }
            .to raise_error(ArgumentError, 'Provide either url, or project_id and merge_request_iid')
        end
      end

      context 'when the merge request does not exist' do
        let(:params) do
          { project_id: project.id.to_s, merge_request_iid: non_existing_record_iid, body: 'Test comment' }
        end

        it 'raises the not-found error' do
          expect { tool.build_variables }
            .to raise_error(::Mcp::Tools::Concerns::ResourceFinder::ResourceNotFoundError,
              'Merge request not found or inaccessible')
        end
      end

      context 'when the url points at a merge request in a nested subgroup' do
        let_it_be(:subgroup) { create(:group, :nested) }
        let_it_be(:nested_project) { create(:project, :public, group: subgroup) }
        let_it_be(:nested_merge_request) { create(:merge_request, :skip_diff_creation, source_project: nested_project) }

        let(:params) { { url: Gitlab::UrlBuilder.build(nested_merge_request), body: 'Test comment' } }

        before_all do
          nested_project.add_developer(user)
        end

        it 'reconstructs the full namespace path and resolves the merge request' do
          expect(nested_project.full_path.count('/')).to be >= 2

          variables = tool.build_variables

          expect(variables[:input][:noteableId]).to eq(nested_merge_request.to_global_id.to_s)
        end
      end

      context 'when the user lacks access to the merge request' do
        let_it_be(:private_project) { create(:project, :private) }
        let_it_be(:private_merge_request) do
          create(:merge_request, :skip_diff_creation, source_project: private_project)
        end

        let(:params) do
          { project_id: private_project.id.to_s, merge_request_iid: private_merge_request.iid, body: 'Test comment' }
        end

        it 'raises the forbidden error with the not-found message' do
          expect { tool.build_variables }
            .to raise_error(::Mcp::Tools::Concerns::ResourceFinder::ResourceForbiddenError,
              'Merge request not found or inaccessible')
        end
      end

      it 'includes the internal flag when provided' do
        params[:internal] = true
        variables = tool.build_variables

        expect(variables[:input][:internal]).to be true
      end
    end

    context 'with a work item target' do
      let(:params) { { project_id: project.id.to_s, work_item_iid: work_item.iid, body: 'Test comment' } }

      it 'builds variables with the work item global ID and body' do
        variables = tool.build_variables

        expect(variables[:input]).to include(
          noteableId: work_item.to_global_id.to_s,
          body: 'Test comment'
        )
      end

      it 'includes the internal flag when provided' do
        params[:internal] = true
        variables = tool.build_variables

        expect(variables[:input][:internal]).to be true
      end

      it 'includes discussion_id when provided' do
        params[:discussion_id] = work_item_discussion.to_global_id.to_s
        variables = tool.build_variables

        expect(variables[:input][:discussionId]).to eq(work_item_discussion.to_global_id.to_s)
      end

      it 'omits optional fields when not provided' do
        variables = tool.build_variables

        expect(variables[:input]).not_to have_key(:internal)
        expect(variables[:input]).not_to have_key(:discussionId)
      end

      it 'resolves the work item from a URL' do
        params.delete(:project_id)
        params[:url] = "https://gitlab.com/#{project.full_path}/-/work_items/#{work_item.iid}"
        variables = tool.build_variables

        expect(variables[:input][:noteableId]).to eq(work_item.to_global_id.to_s)
      end

      it 'resolves the issue from a URL' do
        params.delete(:project_id)
        params[:url] = "https://gitlab.com/#{project.full_path}/-/issues/#{work_item.iid}"
        variables = tool.build_variables

        expect(variables[:input][:noteableId]).to eq(work_item.to_global_id.to_s)
      end

      context 'when work_item_iid is provided without project_id or group_id' do
        let(:params) { { work_item_iid: work_item.iid, body: 'Test comment' } }

        it 'raises ArgumentError' do
          expect { tool.build_variables }
            .to raise_error(ArgumentError, 'Provide project_id or group_id with work_item_iid')
        end
      end

      context 'when project_id is an empty string' do
        let(:params) do
          {
            project_id: '', group_id: non_existing_record_id.to_s, work_item_iid: work_item.iid,
            body: 'Test comment'
          }
        end

        it 'falls back to group_id instead of treating the blank string as present' do
          expect { tool.build_variables }
            .to raise_error(StandardError, "Group '#{non_existing_record_id}' not found or inaccessible")
        end
      end

      context 'when the work item does not exist' do
        let(:params) { { project_id: project.id.to_s, work_item_iid: non_existing_record_iid, body: 'Test comment' } }

        it 'raises ArgumentError' do
          expect { tool.build_variables }
            .to raise_error(not_found_error, "Work item ##{non_existing_record_iid} not found or inaccessible")
        end
      end

      context 'when user lacks access to the parent project' do
        let_it_be(:private_project) { create(:project, :private) }

        let(:params) { { project_id: private_project.id.to_s, work_item_iid: 1, body: 'Test comment' } }

        it 'raises the uniform not-found error' do
          expect { tool.build_variables }
            .to raise_error(StandardError, /not found or inaccessible/)
        end
      end
    end
  end

  describe '#governed_containers' do
    it 'governs a merge request note by the merge request project' do
      expect(tool.governed_containers).to contain_exactly(project)
    end

    it 'governs a project work item note by the work item project' do
      params.replace(project_id: project.full_path, work_item_iid: work_item.iid, body: 'Test comment')

      expect(tool.governed_containers).to contain_exactly(project)
    end

    context 'with a group work item' do
      let_it_be(:group) { create(:group, :public) }
      let_it_be(:group_work_item) { create(:work_item, :epic, namespace: group) }

      let(:params) { { group_id: group.full_path, work_item_iid: group_work_item.iid, body: 'Test comment' } }

      before_all do
        group.add_developer(user)
      end

      it 'governs by the group' do
        allow(tool).to receive(:find_work_item_in_parent!).with(group, group_work_item.iid).and_return(group_work_item)

        expect(tool.governed_containers).to contain_exactly(group)
      end
    end
  end

  describe '#execute' do
    it 'creates a comment on a merge request', :aggregate_failures do
      result = tool.execute

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]['note']['body']).to eq('Test comment')
    end

    it 'creates a comment on a work item', :aggregate_failures do
      params = { project_id: project.id.to_s, work_item_iid: work_item.iid, body: 'Test comment' }
      result = described_class.new(current_user: user, params: params, access_token: nil).execute

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]['note']['body']).to eq('Test comment')
    end

    it 'returns the full payload shape the tool promises', :aggregate_failures do
      result = tool.execute

      expect(result[:structuredContent].keys).to match_array(%w[note errors])

      note = result[:structuredContent]['note']
      expect(note.keys).to match_array(%w[id body internal createdAt updatedAt url author discussion])
      expect(note['author'].keys).to match_array(%w[id name username])
      expect(note['author']['username']).to eq(user.username)
      expect(note['discussion'].keys).to match_array(%w[id])
    end

    it 'creates an internal comment on a merge request', :aggregate_failures do
      params[:internal] = true
      result = tool.execute

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]['note']['internal']).to be(true)
    end

    context 'when replying to a merge request discussion' do
      let(:params) do
        {
          project_id: project.id.to_s,
          merge_request_iid: merge_request.iid,
          body: 'Reply comment',
          discussion_id: mr_discussion.to_global_id.to_s
        }
      end

      it 'creates a reply in the discussion' do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]['note']['discussion']['id']).to eq(mr_discussion.to_global_id.to_s)
        expect(result[:structuredContent]['note']).not_to have_key('resolvable')
      end
    end

    context 'when resolving a work item discussion' do
      let(:params) do
        {
          method: 'resolve_discussion',
          project_id: project.id.to_s,
          work_item_iid: work_item.iid,
          discussion_id: work_item_discussion.id,
          resolved: true
        }
      end

      it 'resolves the discussion and returns the promised payload shape', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to eq(
          'method' => 'resolve_discussion',
          'discussion_id' => work_item_discussion.to_global_id.to_s,
          'resolved' => true,
          'web_url' => Gitlab::UrlBuilder.build(work_item_discussion.first_note)
        )
        expect(work_item.notes.find_discussion(work_item_discussion.id).resolved?).to be(true)
      end

      context 'when the user cannot resolve the discussion' do
        let_it_be(:guest) { create(:user) }

        let(:tool) { described_class.new(current_user: guest, params: params, access_token: nil) }

        before_all do
          project.add_guest(guest)
        end

        it 'returns an error response' do
          result = tool.execute

          expect(result[:isError]).to be(true)
          expect(work_item.notes.find_discussion(work_item_discussion.id).resolved?).to be(false)
        end
      end
    end

    context 'when the resolve result has no discussion hash' do
      let(:params) do
        {
          method: 'resolve_discussion',
          project_id: project.id.to_s,
          work_item_iid: work_item.iid,
          discussion_id: work_item_discussion.id,
          resolved: true
        }
      end

      let(:graphql_result) do
        {
          'data' => {
            'discussionToggleResolve' => {
              'discussion' => nil,
              'errors' => []
            }
          }
        }
      end

      before do
        allow(GitlabSchema).to receive(:execute).and_return(graphql_result)
      end

      it 'returns an error response instead of raising', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to eq('Operation returned no data')
      end
    end

    context 'when the discussion payload is not a hash' do
      let(:params) do
        {
          method: 'resolve_discussion',
          project_id: project.id.to_s,
          work_item_iid: work_item.iid,
          discussion_id: work_item_discussion.id,
          resolved: true
        }
      end

      let(:graphql_result) do
        {
          'data' => {
            'discussionToggleResolve' => {
              'discussion' => 'not-a-discussion',
              'errors' => []
            }
          }
        }
      end

      before do
        allow(GitlabSchema).to receive(:execute).and_return(graphql_result)
      end

      it 'returns an error response instead of raising', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to eq('Operation returned no data')
      end
    end
  end
end
