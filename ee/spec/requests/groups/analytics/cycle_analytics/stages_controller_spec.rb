# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Analytics::CycleAnalytics::StagesController, feature_category: :value_stream_management do
  stages_path = '/groups/:group_id/-/analytics/value_stream_analytics/value_streams/:value_stream_id/stages'

  let_it_be(:user) { create(:user) }
  let_it_be_with_refind(:group) { create(:group) }

  let_it_be(:stages, freeze: false) do
    [
      create(:cycle_analytics_stage, namespace: group, name: "Issue", relative_position: 1),
      create(:cycle_analytics_stage, namespace: group, name: "Code", relative_position: 2)
    ]
  end

  let_it_be(:value_stream, freeze: false) do
    create(
      :cycle_analytics_value_stream,
      namespace: group,
      name: 'First value stream',
      stages: stages
    )
  end

  let(:params) { { group_id: group, value_stream_id: value_stream.id } }

  before_all do
    group.add_reporter(user)
  end

  before do
    stub_licensed_features(cycle_analytics_for_groups: true)

    sign_in(user)
  end

  describe "GET #{stages_path}" do
    subject(:get_index) { get group_analytics_cycle_analytics_value_stream_stages_path(params) }

    it 'succeeds' do
      get_index

      expect(response).to have_gitlab_http_status(:ok)
      expect(response).to match_response_schema('analytics/cycle_analytics/stages', dir: 'ee')
    end

    it 'returns correct start events' do
      get_index

      response_start_events = json_response['stages'].pluck('start_event_identifier')
      start_events = stages.pluck('start_event_identifier')

      expect(response_start_events).to eq(start_events)
    end

    it 'does not include internal events' do
      get_index

      response_event_names = json_response['events'].pluck('name')
      event_names = Gitlab::Analytics::CycleAnalytics::StageEvents.events
      internal_events = Gitlab::Analytics::CycleAnalytics::StageEvents.internal_events
      expected_event_names = (event_names - internal_events).map(&:name)

      expect(response_event_names).to eq(expected_event_names.sort)
    end

    it 'succeeds for subgroups' do
      subgroup = create(:group, parent: group)
      params[:group_id] = subgroup.full_path
      params[:value_stream_id] = create(:cycle_analytics_value_stream, namespace: subgroup).id

      get_index

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'renders `forbidden` based on the response of the service object' do
      stub_licensed_features(cycle_analytics_for_groups: false)

      get_index

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    include_examples 'group permission check on the controller level'
  end

  describe 'data endpoints' do
    let(:stage) { create(:cycle_analytics_stage, namespace: group) }

    before do
      params[:id] = stage.id
    end

    describe "GET #{stages_path}/:id/median" do
      subject(:get_median) { get median_group_analytics_cycle_analytics_value_stream_stage_path(params) }

      it 'matches the response schema' do
        get_median

        expect(response).to match_response_schema('analytics/cycle_analytics/number_or_nil_value', dir: 'ee')
      end

      include_examples 'Value Stream Analytics data endpoint examples'
    end

    describe "GET #{stages_path}/:id/average" do
      subject(:get_average) { get average_group_analytics_cycle_analytics_value_stream_stage_path(params) }

      it 'matches the response schema' do
        get_average

        expect(response).to match_response_schema('analytics/cycle_analytics/number_or_nil_value', dir: 'ee')
      end

      include_examples 'Value Stream Analytics data endpoint examples'
    end

    describe "GET #{stages_path}/:id/records" do
      subject(:get_records) { get records_group_analytics_cycle_analytics_value_stream_stage_path(params) }

      include_examples 'Value Stream Analytics data endpoint examples'
      include_examples 'group permission check on the controller level'

      context 'when sort params are given' do
        before do
          params.merge!(sort: 'duration', direction: 'asc')
        end

        it 'accepts sort params and orders the items (by duration in database)' do
          travel_to DateTime.new(2019, 1, 5) do
            event_1 = create(
              :cycle_analytics_merge_request_stage_event,
              stage_event_hash_id: stage.stage_event_hash_id,
              group_id: stage.namespace.id,
              merge_request_id: 1,
              start_event_timestamp: Time.current,
              end_event_timestamp: 20.days.from_now,
              duration_in_milliseconds: 5000
            )

            event_2 = create(
              :cycle_analytics_merge_request_stage_event,
              stage_event_hash_id: stage.stage_event_hash_id,
              group_id: stage.namespace.id,
              merge_request_id: 2,
              start_event_timestamp: Time.current,
              end_event_timestamp: 1.day.from_now,
              duration_in_milliseconds: 3000
            )

            event_3 = create(
              :cycle_analytics_merge_request_stage_event,
              stage_event_hash_id: stage.stage_event_hash_id,
              group_id: stage.namespace.id,
              merge_request_id: 3,
              start_event_timestamp: Time.current,
              end_event_timestamp: 3.days.from_now,
              duration_in_milliseconds: 15000
            )

            expect_next_instance_of(Gitlab::Analytics::CycleAnalytics::Aggregated::RecordsFetcher) do |records_fetcher|
              records_fetcher.serialized_records do |raw_active_record_scope|
                expect(raw_active_record_scope.pluck(:merge_request_id))
                  .to eq([event_2.merge_request_id, event_1.merge_request_id, event_3.merge_request_id])
              end
            end
          end

          get_records

          expect(response).to have_gitlab_http_status(:ok)
        end
      end

      context 'when paginating' do
        it 'exposes pagination headers' do
          create_list(:cycle_analytics_merge_request_stage_event, 3)
          stub_const('Gitlab::Analytics::CycleAnalytics::Aggregated::RecordsFetcher::MAX_RECORDS', 2)

          allow_next_instance_of(Gitlab::Analytics::CycleAnalytics::Aggregated::RecordsFetcher) do |records_fetcher|
            allow(records_fetcher).to receive(:query).and_return(Analytics::CycleAnalytics::MergeRequestStageEvent.all)
          end

          get_records

          expect(response.headers['X-Next-Page']).to eq('2')
          expect(response.headers['Link']).to include('rel="next"')
        end
      end
    end

    describe "GET #{stages_path}/:id/average_duration_chart" do
      subject(:get_average_duration_chart) do
        get average_duration_chart_group_analytics_cycle_analytics_value_stream_stage_path(params)
      end

      it 'matches the response schema' do
        fake_result = [double(average_duration_in_seconds: 10, date: params[:created_after])]

        expect_next_instance_of(Gitlab::Analytics::CycleAnalytics::Aggregated::DataForDurationChart) do |data|
          expect(data).to receive(:average_by_day).and_return(fake_result)
        end

        get_average_duration_chart

        expect(response).to match_response_schema('analytics/cycle_analytics/average_duration_chart', dir: 'ee')
      end

      it 'fills all dates between the given range' do
        get_average_duration_chart

        expected_dates = (Date.parse(params[:created_after])..Date.parse(params[:created_before])).map(&:to_s)
        actual_dates = json_response.pluck('date')

        expect(actual_dates).to eq(expected_dates)
      end

      include_examples 'Value Stream Analytics data endpoint examples'
      include_examples 'group permission check on the controller level'
    end

    describe "GET #{stages_path}/:id/count" do
      subject(:get_count) { get count_group_analytics_cycle_analytics_value_stream_stage_path(params) }

      it 'matches the response schema' do
        get_count

        expect(response).to be_successful
        expect(json_response['count']).to eq(0)
      end

      include_examples 'Value Stream Analytics data endpoint examples'
      include_examples 'group permission check on the controller level'
    end
  end
end
