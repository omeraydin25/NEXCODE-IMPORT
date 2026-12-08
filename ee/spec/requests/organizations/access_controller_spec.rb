# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Organizations::AccessController, feature_category: :organization do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user) }
  let_it_be(:member) { create(:user) }

  let(:lookup_client) { instance_double(Authn::IamService::LookupRelationshipsClient) }

  before_all do
    create(:organization_user, organization: organization, user: member)
    create(:artifact_registry_namespace_mapping, organization: organization)
  end

  before do
    allow(Authn::IamDataAccessService).to receive(:configured?).and_return(true)
    allow(Authn::TokenExchange::TokenIssuer).to receive(:new)
      .and_return(instance_double(Authn::TokenExchange::TokenIssuer, token: 'ar-token'))
    allow(Authn::IamService::LookupRelationshipsClient).to receive(:new).and_return(lookup_client)
  end

  # @note Stubs only the IAM answer, so the real membership, namespace mapping and role id checks run.
  def stub_artifact_registry_access_manager(can_manage)
    relationships = Array(can_manage ? :artifact_admin : nil).map do |role|
      ::Gitlab::Iam::Relationships::V1::Relationship.new(
        role: ::Gitlab::Iam::Relationships::V1::Role.new(id: ArtifactRegistry::Roles.uuid_for(role))
      )
    end

    allow(lookup_client).to receive(:read)
      .and_return(::Gitlab::Iam::Lookup::V1::ReadRelationshipsResponse.new(relationships: relationships))
  end

  describe 'GET #index' do
    subject(:gitlab_request) { get access_organization_path(organization) }

    context 'when the user is not signed in' do
      it_behaves_like 'organization - redirects to sign in page'
    end

    context 'when the user is signed in' do
      before do
        sign_in(user)
      end

      context 'when the user is an organization owner' do
        before_all do
          create(:organization_user, :owner, organization: organization, user: user)
        end

        it 'renders the mount element', :aggregate_failures do
          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include('id="js-organization-access"')
          expect(response.body).to include(%(data-organization-path="#{organization.path}"))
        end

        it 'tracks the visit_organization_access_page internal event', :clean_gitlab_redis_shared_state do
          expect { gitlab_request }
            .to trigger_internal_events('visit_organization_access_page')
            .with(user: user, additional_properties: { label: 'index' })
            .and increment_usage_metrics(
              'counts.count_total_visit_organization_access_page',
              'counts.count_total_visit_organization_access_page_monthly',
              'counts.count_total_visit_organization_access_page_weekly',
              'redis_hll_counters.count_distinct_user_id_from_visit_organization_access_page_monthly',
              'redis_hll_counters.count_distinct_user_id_from_visit_organization_access_page_weekly'
            )
        end

        context 'when the `organization_access_ui` feature flag is disabled' do
          before do
            stub_feature_flags(organization_access_ui: false)
          end

          it_behaves_like 'organization - not found response'

          it 'does not track the visit_organization_access_page internal event' do
            expect { gitlab_request }.not_to trigger_internal_events('visit_organization_access_page')
          end
        end

        it_behaves_like 'organization - action disabled by org_pages release flag'
      end

      context 'when the user is an organization member without the owner role' do
        before do
          sign_in(member)
          stub_artifact_registry_access_manager(false)
        end

        it_behaves_like 'organization - not found response'
      end

      context 'when the user is a member and IAM cannot answer' do
        before do
          sign_in(member)
          allow(lookup_client).to receive(:read).and_raise(
            Authn::IamService::LookupRelationshipsClient::RequestError.new('down', reason: :unavailable)
          )
        end

        it_behaves_like 'organization - not found response'

        it 'asks IAM' do
          gitlab_request

          expect(lookup_client).to have_received(:read)
        end
      end

      context 'when the user is an Artifact Admin without the owner role' do
        before do
          sign_in(member)
          stub_artifact_registry_access_manager(true)
        end

        it 'renders the mount element', :aggregate_failures do
          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include('id="js-organization-access"')
        end

        context 'when the `organization_access_ui` feature flag is disabled' do
          before do
            stub_feature_flags(organization_access_ui: false)
          end

          it_behaves_like 'organization - not found response'

          it 'does not call IAM' do
            expect(::ArtifactRegistry::AccessManagerCheckService).not_to receive(:new)

            gitlab_request
          end
        end
      end

      context 'when the user is not an organization member' do
        before do
          stub_artifact_registry_access_manager(true)
        end

        it_behaves_like 'organization - not found response'
      end
    end
  end

  describe 'GET #artifact_registry' do
    subject(:gitlab_request) { get artifact_registry_access_organization_path(organization) }

    context 'when the user is not signed in' do
      it_behaves_like 'organization - redirects to sign in page'
    end

    context 'when the user is signed in as an organization owner' do
      before_all do
        create(:organization_user, :owner, organization: organization, user: user)
      end

      before do
        sign_in(user)
      end

      it 'renders the mount element', :aggregate_failures do
        gitlab_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('id="js-organization-access-artifact-registry"')
        expect(response.body).to include(%(data-organization-path="#{organization.path}"))
        expect(response.body).to include('data-can-invite-members="true"')
        expect(response.body).to include(%(data-organization-gid="#{organization.to_global_id}"))
      end

      it 'ends the breadcrumbs with Organization access, then Artifact Registry' do
        gitlab_request

        breadcrumbs_json = Nokogiri::HTML(response.body)
          .at_css('#js-vue-page-breadcrumbs')['data-breadcrumbs-json']
        breadcrumbs = Gitlab::Json::SafeParser.parse(breadcrumbs_json).last(2)

        expect(breadcrumbs).to match([
          a_hash_including(
            'text' => s_('Organization|Organization access'),
            'href' => access_organization_path(organization)
          ),
          a_hash_including('text' => s_('ArtifactRegistry|Artifact Central'))
        ])
      end

      it 'tracks the visit_organization_access_page internal event', :clean_gitlab_redis_shared_state do
        expect { gitlab_request }
          .to trigger_internal_events('visit_organization_access_page')
          .with(user: user, additional_properties: { label: 'artifact_registry' })
          .and increment_usage_metrics(
            'counts.count_total_visit_organization_access_page',
            'counts.count_total_visit_organization_access_page_monthly',
            'counts.count_total_visit_organization_access_page_weekly',
            'redis_hll_counters.count_distinct_user_id_from_visit_organization_access_page_monthly',
            'redis_hll_counters.count_distinct_user_id_from_visit_organization_access_page_weekly'
          )
      end

      context 'when the `organization_access_ui` feature flag is disabled' do
        before do
          stub_feature_flags(organization_access_ui: false)
        end

        it_behaves_like 'organization - not found response'

        it 'does not track the visit_organization_access_page internal event' do
          expect { gitlab_request }.not_to trigger_internal_events('visit_organization_access_page')
        end
      end

      context 'when the `org_admin_area` organization release is disabled' do
        before do
          stub_organization_release(org_admin_area: false)
        end

        it 'renders the mount element with invite not allowed', :aggregate_failures do
          gitlab_request

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include('data-can-invite-members="false"')
        end
      end
    end

    context 'when the user is signed in as an Artifact Admin without the owner role' do
      before do
        sign_in(member)
        stub_artifact_registry_access_manager(true)
      end

      # The invite search lives in the organization admin area, which they can't open.
      it 'renders the mount element with invite not allowed', :aggregate_failures do
        gitlab_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('id="js-organization-access-artifact-registry"')
        expect(response.body).to include('data-can-invite-members="false"')
      end

      context 'when the `organization_access_ui` feature flag is disabled' do
        before do
          stub_feature_flags(organization_access_ui: false)
        end

        it_behaves_like 'organization - not found response'
      end
    end

    context 'when the user is signed in as an organization member who cannot manage access' do
      before do
        sign_in(member)
        stub_artifact_registry_access_manager(false)
      end

      it_behaves_like 'organization - not found response'
    end

    context 'when the user is signed in as an admin who cannot manage Artifact Registry access',
      :enable_admin_mode do
      let_it_be(:admin) { create(:admin) }

      before do
        sign_in(admin)
      end

      it 'renders the mount element with invite not allowed', :aggregate_failures do
        gitlab_request

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('data-can-invite-members="false"')
      end
    end

    context 'when the user is signed in but not an organization member' do
      before do
        sign_in(user)
        stub_artifact_registry_access_manager(true)
      end

      it_behaves_like 'organization - not found response'
    end
  end
end
