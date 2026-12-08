# frozen_string_literal: true

module GitlabSubscriptions
  module API
    module Internal
      class Members < ::API::Base
        feature_category :subscription_management
        urgency :low

        namespace :internal do
          namespace :gitlab_subscriptions do
            resource :namespaces, requirements: ::API::NAMESPACE_OR_PROJECT_REQUIREMENTS do
              before do
                @namespace = find_group(params[:id])

                not_found!('Group Namespace') unless @namespace.present?
              end

              desc 'Returns the direct owners of the namespace' do
                detail 'Lists the direct owners of the namespace.'
                success Entities::Internal::Member
                is_array true
                failure [
                  { code: 401, message: 'Unauthorized' },
                  { code: 404, message: 'Not found' }
                ]
              end
              route_setting :authorization, skip_granular_token_authorization: :subscription_portal_jwt_auth
              get ":id/owners" do
                owners = GroupMembersFinder.new(@namespace, params: { access_levels: ::Gitlab::Access::OWNER })
                  .execute(include_relations: [:direct])
                  .preload_users

                present paginate(owners), with: Entities::Internal::Member, namespace: @namespace
              end
            end

            resource :organizations do
              desc 'List the owners of an organization billed through its nominated group' do
                detail 'Lists the active owners of the organization. Uses keyset pagination. ' \
                  'Returns 404 when the organization is not billed through a nominated group.'
                success Entities::Internal::OrganizationOwner
                is_array true
                failure [
                  { code: 401, message: 'Unauthorized' },
                  { code: 404, message: 'Not found' }
                ]
                tags %w[organizations]
              end
              params do
                requires :id, type: Integer, desc: 'The ID of the organization'
                optional :pagination, type: String, values: %w[keyset], default: 'keyset',
                  desc: 'Pagination method. Only `keyset` is supported.'
                optional :cursor, type: String, limit: 1024, desc: 'Cursor for obtaining the next set of records.'
                optional :order_by, type: String, values: %w[user_id], default: 'user_id',
                  desc: 'Sort results by the specified field.'
                optional :sort, type: String, values: %w[asc desc], default: 'asc',
                  desc: 'Sort results in ascending or descending order.'
                optional :per_page, type: Integer, values: 1..100, default: 20,
                  desc: 'Number of items to list per page.'
              end
              route_setting :authorization, skip_granular_token_authorization: :subscription_portal_jwt_auth
              get ":id/owners" do
                organization = ::Organizations::Organization.find_by_id(params[:id])
                not_found!('Organization') unless organization

                billing_namespace = ::GitlabSubscriptions::OrganizationBilling.billing_namespace(organization)

                unless billing_namespace && billing_namespace.organization_billing_namespace == billing_namespace
                  not_found!('Organization')
                end

                owners = paginate_with_strategies(
                  ::Organizations::OrganizationUser.keyset_order_by_user_id(organization, params[:sort])
                    .owners.with_active_users.preload_users
                )

                # The entity reads only the billing group chain's settings; owners can have thousands of others.
                ActiveRecord::Associations::Preloader.new(
                  records: owners.map(&:user), associations: :notification_settings,
                  scope: NotificationSetting.by_sources(billing_namespace.self_and_ancestors_asc.to_a)
                ).call

                present owners, with: Entities::Internal::OrganizationOwner, namespace: billing_namespace
              end
            end
          end
        end
      end
    end
  end
end
