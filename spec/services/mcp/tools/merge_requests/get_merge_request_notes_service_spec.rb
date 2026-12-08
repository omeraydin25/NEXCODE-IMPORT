# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::MergeRequests::GetMergeRequestNotesService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:merge_request) do
    create(:merge_request, :skip_diff_creation, source_project: project, target_project: project)
  end

  let_it_be(:note) { create(:note_on_merge_request, noteable: merge_request, project: project, author: user) }

  let(:service) { described_class.new(name: 'get_merge_request_notes') }

  before_all do
    project.add_developer(user)
  end

  before do
    service.set_cred(current_user: user)
  end

  describe 'class configuration' do
    it 'inherits from GraphqlService' do
      expect(described_class.superclass).to eq(Mcp::Tools::Base::GraphqlService)
    end

    it 'registers version 0.1.0' do
      expect(described_class.available_versions).to include('0.1.0')
    end

    it 'has correct description' do
      expect(service.description).to eq(
        'Get the notes (comments and system notes) for a specific merge request.'
      )
    end

    it 'is unlisted while it awaits removal' do
      expect(service.unlisted?).to be(true)
    end

    it 'keeps the tools it replaces working through aliases' do
      expect(described_class.tool_aliases).to contain_exactly(
        'list_all_merge_request_notes', 'list_merge_request_discussions'
      )
    end
  end

  describe 'input schema' do
    it 'locks the full input schema for version 0.1.0' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq({
        type: 'object',
        required: [],
        properties: {
          url: {
            type: 'string',
            description: 'GitLab URL of the merge request. ' \
              'Provide this, or project_id and merge_request_iid.'
          },
          project_id: {
            type: 'string',
            description: 'ID or path of the project. Required if url is not provided.'
          },
          merge_request_iid: {
            type: 'integer',
            description: 'Internal ID of the merge request. Required if url is not provided.'
          },
          after: {
            type: 'string',
            description: 'Cursor for forward pagination of notes. ' \
              'Use pageInfo.endCursor from a previous response.'
          },
          before: {
            type: 'string',
            description: 'Cursor for backward pagination of notes. ' \
              'Use pageInfo.startCursor from a previous response.'
          },
          first: {
            type: 'integer',
            description: 'Number of notes to return after the cursor (forward pagination). Max 100.',
            minimum: 1,
            maximum: 100
          },
          last: {
            type: 'integer',
            description: 'Number of notes to return before the cursor (backward pagination). Max 100.',
            minimum: 1,
            maximum: 100
          }
        }
      })
    end
  end

  describe '#execute' do
    let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }
    let(:params) do
      { arguments: { project_id: project.id.to_s, merge_request_iid: merge_request.iid } }
    end

    it 'retrieves the notes connection and resolution counts from the merge request', :aggregate_failures do
      result = service.execute(request: request, params: params)

      expect(result[:isError]).to be(false)
      expect(result[:structuredContent]).to have_key('resolvedDiscussionsCount')
      expect(result[:structuredContent]).to have_key('resolvableDiscussionsCount')
      expect(result[:structuredContent]['notes']).to have_key('nodes')
    end

    it 'instantiates the tool with the resolved version and arguments' do
      expect(Mcp::Tools::MergeRequests::GetMergeRequestNotesTool).to receive(:new).with(
        current_user: user,
        params: params[:arguments],
        version: '0.1.0',
        access_token: nil,
        request: request
      ).and_call_original

      service.execute(request: request, params: params)
    end

    context 'with pagination parameters' do
      let(:params) do
        {
          arguments: {
            project_id: project.id.to_s,
            merge_request_iid: merge_request.iid,
            first: 10,
            after: 'cursor1'
          }
        }
      end

      it 'passes pagination parameters to the tool' do
        expect(Mcp::Tools::MergeRequests::GetMergeRequestNotesTool).to receive(:new).with(
          current_user: user,
          params: hash_including(first: 10, after: 'cursor1'),
          version: '0.1.0',
          access_token: nil,
          request: request
        ).and_call_original

        service.execute(request: request, params: params)
      end
    end

    context 'when current_user is not set' do
      before do
        service.set_cred(current_user: nil)
      end

      it 'returns an error response', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('current_user is not set')
      end
    end

    context 'with several types of merge request notes' do
      let_it_be(:notes_project) { create(:project, :public, :repository) }
      let_it_be(:notes_merge_request) do
        create(:merge_request, source_project: notes_project, target_project: notes_project)
      end

      let(:arguments) { { project_id: notes_project.full_path, merge_request_iid: notes_merge_request.iid } }

      before_all do
        notes_project.add_developer(user)
        create_note_set
      end

      def create_note_set
        first_note = create(:discussion_note_on_merge_request, noteable: notes_merge_request,
          project: notes_project, author: create(:user))
        create(:discussion_note_on_merge_request, noteable: notes_merge_request,
          project: notes_project, author: create(:user), in_reply_to: first_note)
        create(:discussion_note_on_merge_request, :resolved, noteable: notes_merge_request,
          project: notes_project, author: create(:user))
        create(:note, :with_system_note_metadata, noteable: notes_merge_request,
          project: notes_project, author: create(:user))
        create(:diff_note_on_merge_request, noteable: notes_merge_request,
          project: notes_project, author: create(:user))
      end

      def returned_note_ids(result)
        result.dig(:structuredContent, 'notes', 'nodes').to_a.map { |node| node.fetch('id') }
      end

      def expected_note_ids
        notes_merge_request.notes.reload.map { |note| note.to_global_id.to_s }
      end

      it_behaves_like 'an MCP tool that avoids N+1 queries' do
        def create_additional_records
          create_note_set
        end
      end

      it 'returns the exact notes before and after adding more notes', :aggregate_failures do
        control_result = service.execute(params: { arguments: arguments })
        control_ids = returned_note_ids(control_result)

        expect(control_result[:isError]).to be(false)
        expect(control_ids).to match_array(expected_note_ids)

        create_note_set

        second_result = service.execute(params: { arguments: arguments })
        second_ids = returned_note_ids(second_result)

        expect(second_result[:isError]).to be(false)
        expect(second_ids).to match_array(expected_note_ids)
        expect(second_ids - control_ids).not_to be_empty
      end
    end
  end

  describe '#governed_containers' do
    it 'governs nothing for a url that is not a string, so schema validation answers' do
      expect(service.governed_containers({ url: 123 }.with_indifferent_access).containers).to be_empty
    end
  end
end
