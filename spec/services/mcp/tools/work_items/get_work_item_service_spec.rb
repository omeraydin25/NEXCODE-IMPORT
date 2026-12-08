# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::WorkItems::GetWorkItemService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :public) }
  let_it_be(:work_item) { create(:work_item, project: project, title: 'An issue') }

  let(:service) { described_class.new(name: 'get_work_item') }
  let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }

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

    it 'has a description mentioning work item' do
      expect(service.description).to include('work item')
    end
  end

  describe 'input schema' do
    it 'matches the expected contract' do
      expect(described_class.version_metadata('0.1.0')[:input_schema]).to eq(
        {
          type: 'object',
          properties: {
            url: {
              type: 'string',
              description: 'GitLab URL of the work item (a /-/work_items/, /-/issues/, or /-/epics/ URL). ' \
                'Provide this, or work_item_iid with group_id or project_id.'
            },
            group_id: {
              type: 'string',
              description: 'ID or path of the group. Required if URL and project_id are not provided.'
            },
            project_id: {
              type: 'string',
              description: 'ID or path of the project. Required if URL and group_id are not provided.'
            },
            work_item_iid: {
              type: 'integer',
              description: 'Internal ID of the work item. Required if url is not provided.'
            },
            include: {
              type: 'array',
              items: {
                type: 'string',
                enum: %w[notes discussions related_merge_requests]
              },
              maxItems: 3,
              description: 'Associated data to return with the work item. You can request several ' \
                'facets in one call. notes and discussions return the same notes, as a list or as threads, ' \
                'and cannot be combined. ' \
                'notes returns up to 100 notes per call and paginates with the notes_* ' \
                'parameters; for the newest notes, use notes_last without notes_first or ' \
                'notes_after. discussions returns threads with their resolvable and resolved ' \
                'state and the notes of each thread, and paginates forward with the ' \
                'discussions_* parameters; use it for thread structure or unresolved threads. ' \
                'An unresolved thread has resolvable true and resolved false. Use notes for a ' \
                'flat chronological history. related_merge_requests paginates with the ' \
                'related_merge_requests_* parameters and is empty for group-level work items ' \
                'such as epics.'
            },
            notes_first: {
              type: 'integer',
              minimum: 1,
              maximum: 100,
              description: 'Number of notes to return after the cursor (forward pagination). ' \
                'Max 100. Applies only when notes is in include.'
            },
            notes_after: {
              type: 'string',
              description: 'Cursor for forward pagination of notes. Use pageInfo.endCursor ' \
                'from a previous response. Applies only when notes is in include.'
            },
            notes_last: {
              type: 'integer',
              minimum: 1,
              maximum: 100,
              description: 'Number of notes to return before the cursor (backward pagination). ' \
                'Max 100. Applies only when notes is in include.'
            },
            notes_before: {
              type: 'string',
              description: 'Cursor for backward pagination of notes. Use pageInfo.startCursor ' \
                'from a previous response. Applies only when notes is in include.'
            },
            discussions_first: {
              type: 'integer',
              minimum: 1,
              maximum: 100,
              description: 'Number of discussions to return after the cursor (forward pagination). ' \
                'Max 100. Applies only when discussions is in include.'
            },
            discussions_after: {
              type: 'string',
              description: 'Cursor for forward pagination of discussions. Use pageInfo.endCursor ' \
                'from a previous response. Applies only when discussions is in include.'
            },
            discussions_filter: {
              type: 'string',
              enum: %w[all_notes only_comments only_activity],
              description: 'Which discussions to return: all_notes, only_comments to leave out ' \
                'system notes, or only_activity for system notes only. ' \
                'Applies only when discussions is in include.'
            },
            related_merge_requests_first: {
              type: 'integer',
              minimum: 1,
              maximum: 100,
              description: 'Number of related merge requests to return after the cursor ' \
                '(forward pagination). Max 100. ' \
                'Applies only when related_merge_requests is in include.'
            },
            related_merge_requests_after: {
              type: 'string',
              description: 'Cursor for forward pagination of related merge requests. ' \
                'Use pageInfo.endCursor from a previous response. ' \
                'Applies only when related_merge_requests is in include.'
            }
          }
        }
      )
    end
  end

  describe '#execute' do
    context 'when identifying the work item by project_id and iid' do
      let(:params) { { arguments: { project_id: project.id.to_s, work_item_iid: work_item.iid } } }

      it 'returns the work item' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]['title']).to eq('An issue')
      end
    end

    context 'when paginating notes' do
      let_it_be(:old_note) { create(:note, noteable: work_item, project: project, note: 'first note') }
      let_it_be(:new_note) { create(:note, noteable: work_item, project: project, note: 'second note') }

      let(:base_arguments) do
        { project_id: project.id.to_s, work_item_iid: work_item.iid, include: %w[notes] }
      end

      def notes_connection(result)
        result[:structuredContent]['features']['notes']['notes']
      end

      it 'pages forward with notes_first and notes_after', :aggregate_failures do
        first_page = service.execute(request: request, params: { arguments: base_arguments.merge(notes_first: 1) })

        notes = notes_connection(first_page)
        expect(notes['nodes'].map { |n| n['body'] }).to eq(['first note'])
        expect(notes['pageInfo']['hasNextPage']).to be(true)

        second_page = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_first: 1, notes_after: notes['pageInfo']['endCursor']) }
        )

        expect(notes_connection(second_page)['nodes'].map { |n| n['body'] }).to eq(['second note'])
      end

      it 'pages backward with notes_last and notes_before', :aggregate_failures do
        last_page = service.execute(request: request, params: { arguments: base_arguments.merge(notes_last: 1) })

        notes = notes_connection(last_page)
        expect(notes['nodes'].map { |n| n['body'] }).to eq(['second note'])
        expect(notes['pageInfo']['hasPreviousPage']).to be(true)

        previous_page = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_last: 1, notes_before: notes['pageInfo']['startCursor']) }
        )

        expect(notes_connection(previous_page)['nodes'].map { |n| n['body'] }).to eq(['first note'])
      end

      it 'ignores stray pagination params when notes is not included', :aggregate_failures do
        result = service.execute(
          request: request,
          params: { arguments: { project_id: project.id.to_s, work_item_iid: work_item.iid,
                                 notes_first: 1, notes_last: 1 } }
        )

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]['title']).to eq('An issue')
      end

      it 'prefers forward pagination when both page sizes are supplied', :aggregate_failures do
        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_first: 1, notes_last: 1) }
        )

        expect(result[:isError]).to be(false)
        expect(notes_connection(result)['nodes'].pluck('body')).to eq(['first note'])
      end

      it 'prefers the forward cursor when all pagination parameters are supplied', :aggregate_failures do
        first_page = service.execute(request: request, params: { arguments: base_arguments.merge(notes_first: 1) })
        cursor = notes_connection(first_page)['pageInfo']['endCursor']

        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_first: 1, notes_last: 1,
            notes_after: cursor, notes_before: cursor) }
        )

        expect(result[:isError]).to be(false)
        expect(notes_connection(result)['nodes'].pluck('body')).to eq(['second note'])
      end

      it 'pages forward with only notes_after', :aggregate_failures do
        first_page = service.execute(request: request, params: { arguments: base_arguments.merge(notes_first: 1) })
        cursor = notes_connection(first_page)['pageInfo']['endCursor']

        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_after: cursor) }
        )

        expect(result[:isError]).to be(false)
        expect(notes_connection(result)['nodes'].pluck('body')).to eq(['second note'])
      end

      it 'pages backward with only notes_before', :aggregate_failures do
        last_page = service.execute(request: request, params: { arguments: base_arguments.merge(notes_last: 1) })
        cursor = notes_connection(last_page)['pageInfo']['startCursor']

        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(notes_before: cursor) }
        )

        expect(result[:isError]).to be(false)
        expect(notes_connection(result)['nodes'].pluck('body')).to eq(['first note'])
      end
    end

    context 'when paginating discussions' do
      let_it_be(:first_thread) do
        create(:discussion_note_on_work_item, noteable: work_item, project: project, note: 'first thread')
      end

      let_it_be(:first_thread_reply) do
        create(:discussion_note_on_work_item, noteable: work_item, project: project,
          note: 'first thread reply', in_reply_to: first_thread)
      end

      let_it_be(:second_thread) do
        create(:discussion_note_on_work_item, noteable: work_item, project: project, note: 'second thread')
      end

      let(:base_arguments) do
        { project_id: project.id.to_s, work_item_iid: work_item.iid, include: %w[discussions] }
      end

      def discussions_connection(result)
        result[:structuredContent]['features']['notes']['discussions']
      end

      def thread_bodies(connection)
        connection['nodes'].map { |discussion| discussion['notes']['nodes'].pluck('body') }
      end

      it 'pages forward one whole thread at a time', :aggregate_failures do
        first_page = service.execute(
          request: request, params: { arguments: base_arguments.merge(discussions_first: 1) }
        )

        connection = discussions_connection(first_page)
        expect(thread_bodies(connection)).to eq([['first thread', 'first thread reply']])
        expect(connection['pageInfo']['hasNextPage']).to be(true)

        next_page_arguments = base_arguments.merge(
          discussions_first: 1, discussions_after: connection['pageInfo']['endCursor']
        )
        second_page = service.execute(request: request, params: { arguments: next_page_arguments })

        connection = discussions_connection(second_page)
        expect(thread_bodies(connection)).to eq([['second thread']])
        expect(connection['pageInfo']['hasNextPage']).to be(false)
      end

      it 'rejects an unknown discussions_filter' do
        result = service.execute(
          request: request, params: { arguments: base_arguments.merge(discussions_filter: 'everything') }
        )

        expect(result[:isError]).to be(true)
        expect(::Mcp::Tools::Base::Response.error_reason(result))
          .to eq(::Mcp::Tools::Base::Response::Reason::BAD_REQUEST)
      end
    end

    context 'when include requests more than one facet' do
      let(:params) do
        {
          arguments: {
            project_id: project.id.to_s,
            work_item_iid: work_item.iid,
            include: %w[discussions related_merge_requests],
            discussions_first: 100,
            related_merge_requests_first: 100
          }
        }
      end

      it 'returns every requested facet', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(false)

        features = result[:structuredContent]['features']
        expect(features['notes']).to include('discussions')
        expect(features['development']).to include('relatedMergeRequests')
      end
    end

    context 'when include has notes and discussions' do
      let(:params) do
        { arguments: { project_id: project.id.to_s, work_item_iid: work_item.iid, include: %w[notes discussions] } }
      end

      it 'returns a validation error', :aggregate_failures do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include('notes and discussions cannot be combined in include')
      end
    end

    context 'when no identification is provided' do
      let(:params) { { arguments: { include: %w[notes] } } }

      it 'returns a validation error' do
        result = service.execute(request: request, params: params)

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to match(/work_item_iid/)
      end
    end

    context 'when providing removed parameters' do
      let(:base_arguments) { { project_id: project.id.to_s, work_item_iid: work_item.iid } }

      it 'returns a validation error naming related_merge_requests_first when mr_page_size is provided' do
        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(mr_page_size: 10) }
        )

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include(
          'mr_page_size is invalid: unknown parameter; use related_merge_requests_first instead'
        )
      end

      it 'returns a validation error naming related_merge_requests_after when mr_pagination_cursor is provided' do
        result = service.execute(
          request: request,
          params: { arguments: base_arguments.merge(mr_pagination_cursor: 'cursor') }
        )

        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include(
          'mr_pagination_cursor is invalid: unknown parameter; use related_merge_requests_after instead'
        )
      end
    end
  end

  describe '#governed_containers' do
    it 'governs by the project holding the work item' do
      arguments = { url: Gitlab::UrlBuilder.build(work_item) }.with_indifferent_access

      expect(service.governed_containers(arguments).containers).to contain_exactly(project)
    end
  end
end
