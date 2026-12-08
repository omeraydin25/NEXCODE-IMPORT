# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::GroupLinksController, feature_category: :system_access do
  let_it_be(:shared_with_group) { create(:group, :private) }
  let_it_be(:shared_group) { create(:group, :private) }
  let_it_be(:user) { create(:user) }
  let_it_be(:group_member) { create(:user, developer_of: shared_with_group) }
  let_it_be(:project) { create(:project, group: shared_group) }

  before do
    travel_to DateTime.new(2019, 4, 1)
    sign_in(user)
  end

  after do
    travel_back
  end

  shared_examples 'placeholder is passed as `id` parameter' do |action|
    it 'returns a 404' do
      post(
        action,
        params: {
          group_id: shared_group,
          id: ':id'
        },
        format: :json
      )

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe '#update' do
    let_it_be(:link) do
      create(:group_group_link, { shared_group: shared_group, shared_with_group: shared_with_group })
    end

    let(:expiry_date) { 1.month.from_now.to_date }

    subject(:update_group_link) do
      post(
        :update,
        params: {
          group_id: shared_group,
          id: link.id,
          group_link: { group_access: Gitlab::Access::GUEST, expires_at: expiry_date }
        },
        format: :json
      )
    end

    context 'when user has admin access to the shared group' do
      before_all do
        shared_group.add_owner(user)
      end

      before do
        shared_with_group.refresh_members_authorized_projects
      end

      it 'updates existing link' do
        expect(link.group_access).to eq(Gitlab::Access::DEVELOPER)
        expect(link.expires_at).to be_nil

        subject

        link.reload

        expect(link.group_access).to eq(Gitlab::Access::GUEST)
        expect(link.expires_at).to eq(expiry_date)
      end

      context 'when `expires_at` is set' do
        it 'returns correct json response' do
          travel_to Time.now.utc.beginning_of_day

          subject

          expect(json_response).to eq({ "expires_in" => controller.helpers.time_ago_with_tooltip(expiry_date),
                                        "expires_soon" => false })
        end
      end

      context 'when `expires_at` is not set' do
        let(:expiry_date) { nil }

        it 'returns empty json response' do
          subject

          expect(json_response).to be_empty
        end
      end

      it 'updates project permissions', :sidekiq_inline do
        expect { subject }.to change { Ability.allowed?(group_member, :create_release, project) }.from(true).to(false)
      end
    end

    context 'when user does not have admin access to the shared group' do
      it 'renders 404' do
        subject

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    include_examples 'placeholder is passed as `id` parameter', :update

    context 'when rate limited' do
      before_all do
        shared_group.add_owner(user)
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :group_link_mutation, use_second_scope: false do
        let(:current_user) { user }

        def request
          post :update, params: {
            group_id: shared_group,
            id: link.id,
            group_link: { group_access: Gitlab::Access::GUEST }
          }, format: :json
        end
      end

      context 'when the group_link_rate_limit feature flag is disabled' do
        before do
          stub_feature_flags(group_link_rate_limit: false)
        end

        it 'counts the request in log mode', :clean_gitlab_redis_rate_limiting, :request_store do
          rate_limit_state = []
          allow(Gitlab::Instrumentation::RateLimitState)
            .to receive(:track).and_wrap_original do |original, *args|
            original.call(*args)
            rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
          end

          post :update, params: {
            group_id: shared_group,
            id: link.id,
            group_link: { group_access: Gitlab::Access::GUEST }
          }, format: :json

          expect(rate_limit_state)
            .to include('applimiter_group_link_mutation:limit_group_link_changes_by_user_log:allow')
        end
      end
    end
  end

  describe '#destroy' do
    let_it_be_with_reload(:link) do
      create(:group_group_link, { shared_group: shared_group, shared_with_group: shared_with_group })
    end

    subject(:destroy_group_link) do
      post(:destroy, params: { group_id: shared_group, id: link.id })
    end

    context 'when user has admin access to the shared group' do
      before_all do
        shared_group.add_owner(user)
      end

      before do
        shared_with_group.refresh_members_authorized_projects
      end

      it 'deletes existing link' do
        expect { subject }.to change { GroupGroupLink.count }.by(-1)

        expect(response).to have_gitlab_http_status(:found)
        expect(response).to redirect_to(group_group_members_path(shared_group))
        expect(flash[:notice]).to eq(
          'Group invite removed. It might take a few minutes for the changes to user access levels to take effect.'
        )
      end

      it 'updates project permissions', :sidekiq_inline do
        expect { subject }.to change { Ability.allowed?(group_member, :create_release, project) }.from(true).to(false)
      end
    end

    context 'when user does not have admin access to the shared group' do
      it 'renders 404' do
        subject

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    include_examples 'placeholder is passed as `id` parameter', :destroy

    context 'when rate limited' do
      before_all do
        shared_group.add_owner(user)
      end

      it_behaves_like 'rate limited endpoint', rate_limit_key: :group_link_mutation, use_second_scope: false do
        let(:current_user) { user }

        def request
          post :destroy, params: { group_id: shared_group, id: link.id }
        end
      end

      context 'when the group_link_rate_limit feature flag is disabled' do
        before do
          stub_feature_flags(group_link_rate_limit: false)
        end

        it 'counts the request in log mode', :clean_gitlab_redis_rate_limiting, :request_store do
          rate_limit_state = []
          allow(Gitlab::Instrumentation::RateLimitState)
            .to receive(:track).and_wrap_original do |original, *args|
            original.call(*args)
            rate_limit_state = Gitlab::Instrumentation::RateLimitState.payload.fetch(:rate_limit_state, [])
          end

          post :destroy, params: { group_id: shared_group, id: link.id }

          expect(rate_limit_state)
            .to include('applimiter_group_link_mutation:limit_group_link_changes_by_user_log:allow')
        end
      end
    end
  end
end
