# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::API::Internal::Members, :aggregate_failures, :api, feature_category: :subscription_management do
  describe 'GET /internal/gitlab_subscriptions/namespaces/:id/owners', :saas do
    include GitlabSubscriptions::InternalApiHelpers

    let_it_be(:namespace) { create(:group) }

    def owners_path(namespace_id)
      internal_api("namespaces/#{namespace_id}/owners")
    end

    context 'when unauthenticated' do
      it 'returns authentication error' do
        get owners_path(namespace.id)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when authenticated as the subscription portal' do
      before do
        stub_internal_api_authentication
      end

      context 'when the namespace cannot be found' do
        it 'returns an error response' do
          get owners_path(non_existing_record_id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Group Namespace Not Found')
        end
      end

      context 'when the namespace does not have any owners' do
        it 'returns an empty response' do
          get owners_path(namespace.id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to be_empty
        end
      end

      context 'when the namespace has owners and other members' do
        let_it_be(:owner_1) { create(:user) }
        let_it_be_with_reload(:owner_2) { create(:user) }
        let_it_be(:maintainer) { create(:user) }
        let_it_be(:guest) { create(:user) }

        let_it_be(:sub_group_owner) { create(:user) }
        let_it_be(:sub_group) { create(:group, parent: namespace) }

        before_all do
          namespace.add_owner(owner_1)
          namespace.add_owner(owner_2)

          namespace.add_maintainer(maintainer)
          namespace.add_guest(guest)

          sub_group.add_owner(sub_group_owner)
        end

        it 'returns only direct owners of the namespace' do
          expected_response = [
            {
              'user' => {
                'id' => owner_1.id,
                'username' => a_kind_of(String),
                'name' => a_kind_of(String),
                'public_email' => nil
              },
              'access_level' => 50,
              'notification_email' => a_kind_of(String)
            },
            {
              'user' => {
                'id' => owner_2.id,
                'username' => a_kind_of(String),
                'name' => a_kind_of(String),
                'public_email' => nil
              },
              'access_level' => 50,
              'notification_email' => a_kind_of(String)
            }
          ]

          expected_pagination_headers = {
            'X-Per-Page' => '20',
            'X-Page' => '1',
            'X-Next-Page' => '',
            'X-Prev-Page' => '',
            'X-Total' => '2',
            'X-Total-Pages' => '1'
          }

          get owners_path(namespace.id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.headers).to match(hash_including(expected_pagination_headers))

          expect(json_response.count).to eq(2)
          expect(json_response).to match_array(expected_response)
        end

        context 'when the owner is inactive' do
          before do
            owner_2.block!
          end

          it 'does not return inactive users' do
            get owners_path(namespace.id), headers: internal_api_headers

            expect(response).to have_gitlab_http_status(:ok)
            expect(json_response.count).to eq(1)
            expect(json_response.first['user']['id']).to eq(owner_1.id)
          end
        end
      end
    end
  end

  describe 'GET /internal/gitlab_subscriptions/organizations/:id/owners', :saas do
    include GitlabSubscriptions::InternalApiHelpers

    let_it_be(:organization_gitlab_subscription) { create(:organization_gitlab_subscription) }
    let_it_be(:organization) { organization_gitlab_subscription.organization }
    let_it_be(:namespace) { organization_gitlab_subscription.gitlab_subscription.namespace }

    def organization_owners_path(organization_id)
      internal_api("organizations/#{organization_id}/owners")
    end

    context 'when unauthenticated' do
      it 'returns authentication error' do
        get organization_owners_path(organization.id)

        expect(response).to have_gitlab_http_status(:unauthorized)
      end
    end

    context 'when authenticated as the subscription portal' do
      before do
        stub_internal_api_authentication
      end

      context 'when the organization cannot be found' do
        it 'returns an error response' do
          get organization_owners_path(non_existing_record_id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Organization Not Found')
        end
      end

      context 'when the organization has no nominated billing group' do
        it 'returns an error response' do
          get organization_owners_path(create(:organization).id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Organization Not Found')
        end
      end

      context 'when the nominated group has moved out of the organization' do
        it 'returns an error response' do
          stale_link = create(:organization_gitlab_subscription)
          stale_link.gitlab_subscription.namespace.update_column(:organization_id, create(:organization).id)

          get organization_owners_path(stale_link.organization_id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Organization Not Found')
        end
      end

      context 'when the organization_billing feature flag is disabled' do
        before do
          stub_feature_flags(organization_billing: false)
        end

        it 'returns an error response' do
          get organization_owners_path(organization.id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:not_found)
          expect(json_response['message']).to eq('404 Organization Not Found')
        end
      end

      context 'when the organization is billed through its nominated group' do
        let_it_be(:owner) { create(:organization_owner, organization: organization).user }
        let_it_be_with_reload(:blocked_owner) { create(:organization_owner, organization: organization).user }
        let_it_be(:org_user) { create(:organization_user, organization: organization).user }
        let_it_be(:group_owner) { create(:user, owner_of: namespace) }
        let_it_be(:other_organization_owner) { create(:organization_owner).user }

        it 'returns only the active organization owners' do
          blocked_owner.block!

          get organization_owners_path(organization.id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response).to contain_exactly(
            {
              'user' => {
                'id' => owner.id,
                'username' => owner.username,
                'name' => owner.name,
                'public_email' => nil
              },
              'notification_email' => owner.notification_email_or_default
            }
          )
        end

        it 'returns the notification email the owner set for the nominated group' do
          group_email = 'owner+billing@example.com'
          create(:email, :confirmed, user: owner, email: group_email)
          create(:notification_setting, user: owner, source: namespace, notification_email: group_email)

          get organization_owners_path(organization.id), headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response.find { |o| o.dig('user', 'id') == owner.id }['notification_email']).to eq(group_email)
        end

        it 'paginates the owners with a cursor' do
          get organization_owners_path(organization.id), params: { per_page: 1 }, headers: internal_api_headers

          first_page = json_response.map { |o| o.dig('user', 'id') }
          next_cursor = response.headers['X-NEXT-CURSOR']

          get organization_owners_path(organization.id), params: { per_page: 1, cursor: next_cursor },
            headers: internal_api_headers

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.headers['X-NEXT-CURSOR']).to be_nil
          expect(first_page + json_response.map { |o| o.dig('user', 'id') })
            .to contain_exactly(owner.id, blocked_owner.id)
        end

        it 'sorts the owners by user ID in the requested direction' do
          owner_ids = [owner.id, blocked_owner.id].sort

          get organization_owners_path(organization.id), headers: internal_api_headers

          expect(json_response.map { |o| o.dig('user', 'id') }).to eq(owner_ids)

          get organization_owners_path(organization.id), params: { sort: 'desc' }, headers: internal_api_headers

          expect(json_response.map { |o| o.dig('user', 'id') }).to eq(owner_ids.reverse)
        end

        it 'preloads only the notification settings of the nominated group and its ancestors' do
          recorder = ActiveRecord::QueryRecorder.new do
            get organization_owners_path(organization.id), headers: internal_api_headers
          end

          settings_queries = recorder.log.grep(/FROM "notification_settings"/)

          expect(settings_queries).to be_present
          expect(settings_queries).to all(include(%("notification_settings"."source_id" = #{namespace.id})))
        end

        it 'looks up the organization and its nominated group once' do
          recorder = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            get organization_owners_path(organization.id), headers: internal_api_headers
          end

          expect(recorder.log.grep(/FROM "organizations" WHERE "organizations"."id" = #{organization.id} /).size)
            .to eq(1)
          expect(recorder.log.grep(/"organization_gitlab_subscriptions"."organization_id" = #{organization.id} /).size)
            .to eq(1)
        end

        it 'avoids N+1 queries' do
          control = ActiveRecord::QueryRecorder.new(skip_cached: false) do
            get organization_owners_path(organization.id), headers: internal_api_headers
          end

          create_list(:organization_owner, 2, organization: organization)

          expect do
            get organization_owners_path(organization.id), headers: internal_api_headers
          end.not_to exceed_all_query_limit(control)
        end
      end
    end
  end
end
