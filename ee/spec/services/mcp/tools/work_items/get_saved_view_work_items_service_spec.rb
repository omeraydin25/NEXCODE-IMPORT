# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::WorkItems::GetSavedViewWorkItemsService, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:other_work_item) { create(:work_item, :issue, project: project) }

  let(:service) { described_class.new(name: 'get_saved_view_work_items') }
  let(:request) { Grape::Request.new(Rack::MockRequest.env_for('/api/v4/mcp')) }

  before_all do
    group.add_developer(user)
  end

  before do
    service.set_cred(current_user: user)
    stub_licensed_features(
      issuable_health_status: true,
      iterations: true,
      issue_weights: true
    )
  end

  # Helper to execute the service and verify the work items query received the expected variables
  def execute_and_verify_variables(expected_variables)
    allow(GitlabSchema).to receive(:execute).and_call_original

    result = service.execute(request: request, params: { arguments: params_arguments })

    expect(result[:isError]).to be(false)
    expect(GitlabSchema).to have_received(:execute).with(
      a_string_including('GetWorkItemsFull'),
      variables: hash_including(expected_variables),
      context: anything
    )

    result
  end

  describe '#execute' do
    # The 12 extra queries are per-row root-ancestor/SAML lookups and converted-status queries,
    # which should drop to 0 once this issue is fixed.
    # TODO: https://gitlab.com/gitlab-org/gitlab/-/work_items/638683
    it_behaves_like 'an MCP tool that avoids N+1 queries', threshold: 12 do
      let_it_be(:view_group) { create(:group, :public) }
      let_it_be(:query_saved_view) do
        create(:saved_view, namespace: view_group, author: user, filter_data: { state: 'opened' })
      end

      let(:arguments) { { group_id: view_group.full_path, saved_view_id: query_saved_view.to_global_id.to_s } }

      before_all do
        view_group.add_developer(user)
        create_view_work_items
      end

      before do
        stub_licensed_features(issuable_health_status: true, iterations: true, issue_weights: true,
          work_item_status: true, custom_fields: true)
      end

      def create_additional_records
        2.times { |index| create_view_work_items(index + 1) }
      end

      def create_view_work_items(index = 0)
        subgroup = create(:group, :public, parent: create(:group, :public, parent: view_group))
        item_project = create(:project, :public, group: subgroup)
        parent = create(:work_item, :issue, project: item_project, author: create(:user))
        create(:work_item_current_status, work_item: parent, system_defined_status_id: 2)
        cadence = create(:iterations_cadence, group: subgroup)
        iteration = create(:iteration, iterations_cadence: cadence,
          start_date: 1.week.ago, due_date: 1.week.from_now)
        child = create(:work_item, :task, project: item_project, author: create(:user), iteration: iteration,
          assignees: [create(:user)], milestone: create(:milestone, group: subgroup),
          weight: index + 1, health_status: %i[on_track needs_attention at_risk][index])
        create(:work_item_current_status, work_item: child, system_defined_status_id: (index % 2) + 1)
        custom_field = create(:custom_field, :number, namespace: view_group)
        create(:work_item_type_custom_field, custom_field: custom_field, work_item_type: child.work_item_type)
        create(:work_item_number_field_value, work_item: child, custom_field: custom_field, value: child.id)
        create(:label_link, label: create(:group_label, group: subgroup), target: child)
        create(:work_items_dates_source, :fixed, work_item: child,
          start_date: Date.current + index, due_date: 1.week.from_now.to_date + index)
        create(:parent_link, work_item: child, work_item_parent: parent)
      end
    end
  end

  describe 'integration with EE filters', :aggregate_failures do
    context 'with healthStatusFilter' do
      let_it_be(:healthy_work_item) do
        create(:work_item, :issue, project: project, health_status: :on_track)
      end

      let_it_be(:saved_view) do
        create(:saved_view,
          namespace: group,
          author: user,
          name: 'On Track items',
          filter_data: { health_status_filter: 'on_track' }
        )
      end

      let(:params_arguments) { { group_id: group.id.to_s, saved_view_id: saved_view.to_global_id.to_s } }

      it 'passes healthStatusFilter to the work items query' do
        result = execute_and_verify_variables(healthStatusFilter: 'onTrack')

        expect(result[:isError]).to be(false)
        iids = result[:structuredContent].dig('workItems', 'nodes').pluck('iid')
        expect(iids).to include(healthy_work_item.iid.to_s)
        expect(iids).not_to include(other_work_item.iid.to_s)
      end

      it 'does not report healthStatusFilter as unsupported' do
        result = service.execute(request: request, params: { arguments: params_arguments })

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).not_to have_key('warnings')
      end
    end

    context 'with iteration filters' do
      let_it_be(:iteration_cadence) { create(:iterations_cadence, group: group) }
      let_it_be(:iteration) do
        create(:iteration, iterations_cadence: iteration_cadence,
          start_date: 1.week.ago, due_date: 1.week.from_now)
      end

      let_it_be(:iteration_work_item) do
        create(:work_item, :issue, project: project, iteration: iteration)
      end

      let_it_be(:saved_view) do
        create(:saved_view,
          namespace: group,
          author: user,
          name: 'Current iteration',
          filter_data: { iteration_id: [iteration.id.to_s] }
        )
      end

      let(:params_arguments) { { group_id: group.id.to_s, saved_view_id: saved_view.to_global_id.to_s } }

      it 'passes iterationId to the work items query' do
        result = execute_and_verify_variables(iterationId: [iteration.id.to_s])

        expect(result[:isError]).to be(false)
        iids = result[:structuredContent].dig('workItems', 'nodes').pluck('iid')
        expect(iids).to include(iteration_work_item.iid.to_s)
        expect(iids).not_to include(other_work_item.iid.to_s)
      end
    end

    context 'with iterationWildcardId filter' do
      let_it_be(:saved_view) do
        create(:saved_view,
          namespace: group,
          author: user,
          name: 'Current iteration wildcard',
          filter_data: { iteration_wildcard_id: 'CURRENT' }
        )
      end

      let(:params_arguments) { { group_id: group.id.to_s, saved_view_id: saved_view.to_global_id.to_s } }

      it 'passes iterationWildcardId to the work items query' do
        result = execute_and_verify_variables(iterationWildcardId: 'CURRENT')

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent].dig('workItems', 'nodes')).to be_an(Array)
      end
    end

    context 'with weight filter' do
      let_it_be(:weighted_work_item) do
        create(:work_item, :issue, project: project, weight: 3)
      end

      let_it_be(:saved_view) do
        create(:saved_view,
          namespace: group,
          author: user,
          name: 'Weight 3',
          filter_data: { weight: '3' }
        )
      end

      let(:params_arguments) { { group_id: group.id.to_s, saved_view_id: saved_view.to_global_id.to_s } }

      it 'passes weight to the work items query' do
        result = execute_and_verify_variables(weight: '3')

        expect(result[:isError]).to be(false)
        iids = result[:structuredContent].dig('workItems', 'nodes').pluck('iid')
        expect(iids).to include(weighted_work_item.iid.to_s)
        expect(iids).not_to include(other_work_item.iid.to_s)
      end
    end

    context 'with combined CE and EE filters' do
      let_it_be(:label) { create(:group_label, group: group, title: 'bug') }

      let_it_be(:saved_view) do
        create(:saved_view,
          namespace: group,
          author: user,
          name: 'Combined CE+EE',
          filter_data: {
            state: 'opened',
            label_ids: [label.id],
            health_status_filter: 'needs_attention'
          }
        )
      end

      let(:params_arguments) { { group_id: group.id.to_s, saved_view_id: saved_view.to_global_id.to_s } }

      it 'passes both CE and EE filters to the work items query' do
        result = execute_and_verify_variables(
          state: 'opened',
          labelName: [label.title],
          healthStatusFilter: 'needsAttention'
        )

        expect(result[:isError]).to be(false)
        nodes = result[:structuredContent].dig('workItems', 'nodes')
        expect(nodes).to be_an(Array)
      end

      it 'does not report any unsupported filter warnings' do
        result = service.execute(request: request, params: { arguments: params_arguments })

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).not_to have_key('warnings')
      end
    end
  end
end
