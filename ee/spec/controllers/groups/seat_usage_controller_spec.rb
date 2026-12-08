# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::SeatUsageController, feature_category: :seat_cost_management do
  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }

  describe 'GET show' do
    before do
      sign_in(user)
    end

    def get_show(format: :html, group_id: group)
      get :show, params: { group_id: group_id }, format: format
    end

    subject { response }

    context 'when authorized' do
      before_all do
        group.add_owner(user)
      end

      context 'when html format' do
        it 'redirects to /groups/%{group_id}/-/seat_usage' do
          get_show

          expect(response).to redirect_to(group_usage_quotas_path(group, anchor: 'seats-quota-tab'))
        end

        it 'responds with 404 Not Found if the group is not top-level group' do
          subgroup = create(:group, :private, :nested)
          subgroup.add_owner(user)

          get_show(group_id: subgroup)

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when csv format' do
        it 'responds with 404 Not Found if the group is not top-level group' do
          subgroup = create(:group, :private, :nested)
          subgroup.add_owner(user)
          get_show(group_id: subgroup, format: :csv)

          expect(response).to have_gitlab_http_status(:not_found)
        end

        context 'when the group is a top-level group' do
          before do
            allow(Groups::SeatUsageExportService).to receive(:execute).with(group, user).and_return(result)
          end

          context 'when export is successful' do
            let(:csv_data) do
              <<~CSV
                Name,Username,State
                Administrator,root,active
              CSV
            end

            let(:result) { ServiceResponse.success(payload: csv_data) }

            it 'streams the csv with 200 status code' do
              get_show(format: :csv)

              expect(response).to have_gitlab_http_status(:ok)
              expect(response.headers['Content-Type']).to eq('text/csv; charset=utf-8; header=present')
              expect(response.body).to eq(csv_data)
            end
          end

          context 'when export fails' do
            let(:result) { ServiceResponse.error(message: 'Something went wrong!') }

            it 'sets alert message and redirects' do
              get_show(format: :csv)

              expect(flash[:alert]).to eq 'Failed to generate export, please try again later.'
              expect(response).to redirect_to(group_usage_quotas_path(group, anchor: 'seats-quota-tab'))
            end
          end
        end

        context 'with the billed users scan rate limit', :clean_gitlab_redis_rate_limiting do
          include GitlabSubscriptions::BilledUsersScanRateLimitHelpers

          let_it_be(:other_group) { create(:group, :private, owners: user) }

          let(:current_user) { user }

          def request
            get_show(format: :csv)
          end

          def request_with_second_scope
            get_show(format: :csv, group_id: other_group)
          end

          before do
            allow(Groups::SeatUsageExportService).to receive(:execute).and_return(ServiceResponse.success(payload: ''))
            allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
          end

          context 'when enforce_billed_users_scan_rate_limits is disabled' do
            before do
              stub_feature_flags(enforce_billed_users_scan_rate_limits: false)

              exhaust_billed_users_scan_rate_limit(user, group, key: :seat_usage_export)
            end

            it 'streams the csv over the limit' do
              request

              expect(response).to have_gitlab_http_status(:ok)
            end
          end

          it_behaves_like 'rate limited endpoint', rate_limit_key: :seat_usage_export, with_redirect: true
          it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_minute, with_redirect: true
          it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_hour, with_redirect: true
          it_behaves_like 'rate limited endpoint', rate_limit_key: :billed_users_scan_per_day, with_redirect: true

          it 'rejects the export over the limit' do
            exhaust_billed_users_scan_rate_limit(user, group)

            request

            expect(response).to redirect_to(group_usage_quotas_path(group, anchor: 'seats-quota-tab'))
            expect(flash[:alert]).to eq(_('This endpoint has been requested too many times. Try again later.'))
            expect(Groups::SeatUsageExportService).not_to have_received(:execute)
          end

          context 'when the export window is exceeded' do
            before do
              exhaust_billed_users_scan_rate_limit(user, group, key: :seat_usage_export)
            end

            it 'redirects to the seats tab without exporting or counting the scan windows' do
              request

              expect(response).to redirect_to(group_usage_quotas_path(group, anchor: 'seats-quota-tab'))
              expect(Groups::SeatUsageExportService).not_to have_received(:execute)
              GitlabSubscriptions::BilledUsersScanRateLimit::RATE_LIMIT_KEYS.each do |key|
                expect(Gitlab::ApplicationRateLimiter).not_to have_received(:throttled?).with(key, any_args)
              end
            end
          end
        end
      end
    end

    context 'when unauthorized' do
      before_all do
        group.add_developer(user)
      end

      context 'when html format' do
        it 'renders 403 when user is not an owner' do
          get_show

          is_expected.to have_gitlab_http_status(:forbidden)
        end
      end

      context 'when csv format' do
        it 'renders 403 when user is not an owner' do
          get_show(format: :csv)

          is_expected.to have_gitlab_http_status(:forbidden)
        end
      end
    end
  end
end
