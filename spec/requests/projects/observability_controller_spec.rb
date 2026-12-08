# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::ObservabilityController, feature_category: :observability do
  include ContentSecurityPolicyHelpers
  include ReactiveCachingHelpers

  let_it_be(:group) { create(:group, :public) }
  let_it_be(:project) { create(:project, :public, namespace: group) }
  let_it_be(:user, freeze: false) { create(:user, maintainer_of: group) }

  before do
    sign_in(user)
    stub_feature_flags(observability_sass_features: group)
    allow(Observability::O11yToken).to receive(:generate_tokens).and_return({ 'testToken' => 'value' })
    allow_next_instance_of(Observability::ObservabilityPresenter) do |instance|
      allow(instance).to receive(:auth_tokens).and_return({ 'test_token' => 'value' })
    end
  end

  shared_examples 'redirects to 404' do
    it 'returns 404' do
      subject

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe 'GET #show' do
    subject(:observability_page) { get project_observability_path(project, 'alerts') }

    it_behaves_like 'observability requires feature flag'
    it_behaves_like 'observability requires permissions'

    context 'when user is not authenticated' do
      before do
        sign_out(user)
      end

      it 'redirects to sign in page' do
        observability_page

        expect(response).to redirect_to(new_user_session_path)
      end
    end

    context 'when an ancestor group has an observability setting' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      subject(:services_page) { get project_observability_path(project, 'services') }

      it 'renders the iframe container markup with the o11y url' do
        services_page

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('js-observability')
        expect(response.body).to include('observability-container')
      end

      it 'exposes the correct o11y url and path via JSON' do
        get project_observability_path(project, 'services', format: :json)

        expect(json_response).to include(
          'path' => 'services',
          'o11y_url' => 'https://observability.example.com'
        )
      end

      context 'when checking iframe partial markup' do
        before do
          services_page
        end

        it_behaves_like 'renders observability iframe'
      end

      it 'tracks the visit_project_observability_dashboard internal event', :clean_gitlab_redis_shared_state do
        expect { services_page }
          .to trigger_internal_events('visit_project_observability_dashboard')
          .with(user: user, project: project, namespace: project.namespace,
            additional_properties: { label: 'services' }, category: 'Projects::ObservabilityController')
          .and increment_usage_metrics(
            'redis_hll_counters.count_distinct_user_id_from_visit_project_observability_dashboard_monthly',
            'redis_hll_counters.count_distinct_user_id_from_visit_project_observability_dashboard_weekly'
          )
      end
    end

    context 'when the project is in a subgroup covered by a parent group setting' do
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:subgroup_project) { create(:project, :public, namespace: subgroup) }
      let_it_be(:subgroup_owner) { create(:user) }

      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      before_all do
        subgroup.add_owner(subgroup_owner)
      end

      it 'renders the portal page for a member of the parent group', :aggregate_failures do
        get project_observability_path(subgroup_project, 'services')

        expect(response).to have_gitlab_http_status(:ok)
        expect(response.body).to include('js-observability')
      end

      context 'when the user is only a member of the subgroup' do
        before do
          sign_in(subgroup_owner)
        end

        where(:format) { [:html, :json] }

        with_them do
          it 'returns 404' do
            get project_observability_path(subgroup_project, 'services', format: format)

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end
    end

    context 'when no ancestor group has an observability setting' do
      subject(:services_page) { get project_observability_path(project, 'services') }

      it 'redirects to the group observability setup page' do
        services_page

        expect(response).to redirect_to(group_observability_setup_path(group))
      end

      it 'does not track the visit_project_observability_dashboard internal event' do
        expect { services_page }.not_to trigger_internal_events('visit_project_observability_dashboard')
      end
    end

    context 'when project belongs to a personal namespace' do
      let_it_be(:personal_project) { create(:project, :public, :in_user_namespace) }
      let_it_be(:owner) { personal_project.first_owner }
      let_it_be(:developer) { create(:user, developer_of: personal_project) }

      before do
        stub_feature_flags(observability_saas_features_user_namespace: personal_project.root_namespace)
      end

      subject(:personal_observability) { get project_observability_path(personal_project, 'services') }

      context 'when the namespace has an observability setting' do
        let!(:observability_setting) do
          create(:observability_group_o11y_setting, group: personal_project.namespace,
            o11y_service_url: 'https://observability.example.com')
        end

        before do
          sign_in(developer)
        end

        it 'renders the iframe container markup' do
          personal_observability

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.body).to include('js-observability')
          expect(response.body).to include('observability-container')
        end
      end

      context 'when the namespace has no observability setting' do
        using RSpec::Parameterized::TableSyntax

        let_it_be(:guest) { create(:user, guest_of: personal_project) }

        where(:role, :expected_status, :expected_redirect, :expected_body) do
          :owner     | :found     | lazy { project_observability_setup_path(personal_project) } | nil
          :developer | :ok        | nil | 'Observability is not enabled'
          :guest     | :not_found | nil | nil
        end

        with_them do
          let(:acting_user) { { owner: owner, developer: developer, guest: guest }.fetch(role) }

          before do
            sign_in(acting_user)
          end

          it "responds correctly for #{params[:role]}" do
            personal_observability

            if expected_redirect
              expect(response).to redirect_to(expected_redirect)
            else
              expect(response).to have_gitlab_http_status(expected_status)
            end

            expect(response.body).to include(expected_body) if expected_body
          end
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(observability_saas_features_user_namespace: false)
          sign_in(owner)
        end

        it 'returns 404' do
          personal_observability

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with an invalid path parameter' do
      where(:format) { [:html, :json] }

      with_them do
        subject { get project_observability_path(project, 'invalid-path', format: format) }

        it_behaves_like 'redirects to 404'
      end
    end

    context 'with JSON format' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      subject(:get_json) do
        get project_observability_path(project, 'services', format: :json)
      end

      context 'when no ancestor has an observability setting' do
        let!(:observability_setting) { nil }

        it 'redirects to the group observability setup page' do
          get_json

          expect(response).to redirect_to(group_observability_setup_path(group))
        end
      end
    end

    context 'with the per-user BFF flag' do
      using RSpec::Parameterized::TableSyntax

      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      let_it_be(:subgroup_project) { create(:project, :public, namespace: create(:group, parent: group)) }
      let(:shared_tokens_json) { { 'auth_tokens' => { 'test_token' => 'value' } } }
      let(:shared_tokens_attr) { 'data-auth-tokens-test-token="value"' }
      let(:session_endpoint_attr) do
        %(data-session-endpoint="#{project_observability_session_path(target_project)}")
      end

      where(:target_project, :bff_enabled, :expected_auth_tokens, :rendered_attr, :omitted_attr, :token_fetches) do
        ref(:project) | false | ref(:shared_tokens_json) | ref(:shared_tokens_attr) | 'data-session-endpoint' | 2
        ref(:project) | true | {} | ref(:session_endpoint_attr) | 'data-auth-tokens' | 0
        ref(:subgroup_project) | true | {} | ref(:session_endpoint_attr) | 'data-auth-tokens' | 0
      end

      with_them do
        before do
          stub_feature_flags(observability_per_user_bff_auth: bff_enabled && group)
        end

        it 'returns the JSON structure with shared auth tokens only when the flag is off', :aggregate_failures do
          get project_observability_path(target_project, 'services', format: :json)

          expect(response).to have_gitlab_http_status(:ok)
          expect(response.content_type).to include('application/json')
          expect(json_response).to include(
            'o11y_url' => 'https://observability.example.com',
            'path' => 'services',
            'title' => s_('Observability|Services'),
            'query_params' => {}
          )
          expect(json_response.slice('auth_tokens')).to eq(expected_auth_tokens)
        end

        it 'renders either the shared auth tokens or the session endpoint into the page', :aggregate_failures do
          get project_observability_path(target_project, 'services')

          expect(response.body).to include(rendered_attr)
          expect(response.body).not_to include(omitted_attr)
        end

        it 'logs in to the shared account only when the flag is off' do
          # Replaces the top-level auth_tokens stub so the real token fetch runs.
          allow_next_instance_of(Observability::ObservabilityPresenter) do |presenter|
            synchronous_reactive_cache(presenter)
          end

          expect(Observability::O11yToken).to receive(:generate_tokens).exactly(token_fetches).times

          get project_observability_path(target_project, 'services', format: :json)
          get project_observability_path(target_project, 'services')
        end
      end
    end

    context 'with sub-path routing' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      {
        'alerts' => s_('Observability|Alerts'),
        'alerts/edit' => s_('Observability|Alerts'),
        'dashboard/my-dashboard' => s_('Observability|Dashboard'),
        'messaging-queues/kafka/detail' => s_('Observability|Messaging queues'),
        'services/my-service/top-level-operations' => s_('Observability|Services')
      }.each do |sub_path, expected_title|
        it "routes #{sub_path} to the controller and resolves the correct title" do
          path = if sub_path.include?('/')
                   project_observability_sub_path_path(project, sub_path, format: :json)
                 else
                   project_observability_path(project, sub_path, format: :json)
                 end

          get path

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['title']).to eq(expected_title)
          expect(json_response['path']).to eq(sub_path)
        end
      end

      context 'with bare top-level-only prefixes (sub-path required)' do
        where(:bare_path) do
          ['infrastructure-monitoring']
        end

        with_them do
          it 'returns 404' do
            get project_observability_path(project, bare_path)

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end

      context 'with path traversal attempts' do
        where(:url_suffix) do
          [
            ['alerts/../admin'],
            ['alerts/%2e%2e/admin'],
            ['alerts/%252e%252e/admin'],
            ['..%2Fadmin']
          ]
        end

        with_them do
          it 'returns 400 or 404' do
            get "/#{project.full_path}/-/observability/#{url_suffix}"

            expect(response.status).to be_in([400, 404])
          end
        end
      end

      context 'when path traversal is detected by the controller' do
        before do
          allow(Gitlab::PathTraversal).to receive(:check_path_traversal!)
            .and_raise(Gitlab::PathTraversal::PathTraversalAttackError)
        end

        it 'returns 404' do
          get project_observability_path(project, 'alerts')

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with query parameter forwarding' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      it 'forwards allowed params and strips disallowed ones' do
        get project_observability_path(project, 'alerts', format: :json, ruleId: 'abc-123', evil: 'bad',
          tab: 'overview')

        expect(json_response['query_params']).to eq({ 'ruleId' => 'abc-123', 'tab' => 'overview' })
      end

      it 'drops all params when the query string exceeds the max bytes limit' do
        get project_observability_path(project, 'alerts', format: :json, ruleId: 'abc-123',
          search: 'x' * 10_001)

        expect(json_response['query_params']).to eq({})
      end
    end
  end

  describe 'Content Security Policy' do
    let(:csp_header) { response.headers['Content-Security-Policy'] }
    let(:frame_src_values) { find_csp_directive('frame-src', header: csp_header) }

    before do
      stub_feature_flags(observability_sass_features: group)
    end

    shared_examples 'does not modify frame-src directive' do
      let(:baseline_frame_src_values) do
        get project_path(project)
        find_csp_directive('frame-src', header: response.headers['Content-Security-Policy'])
      end

      it 'does not modify frame-src directive' do
        expect(frame_src_values).to match_array(baseline_frame_src_values)
      end
    end

    context 'when no ancestor has an observability setting' do
      it 'redirects to the group observability setup page' do
        get project_observability_path(project, 'services')

        expect(response).to redirect_to(group_observability_setup_path(group))
      end
    end

    context 'when an ancestor group has an observability setting' do
      let(:o11y_url) { 'https://observability.example.com' }

      before do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: o11y_url)
        allow(Observability::O11yToken).to receive(:generate_tokens).and_return({ 'testToken' => 'value' })

        get project_observability_path(project, 'services')
      end

      it 'adds the o11y_service_url to the frame-src directive' do
        expect(frame_src_values).to include("'self'", o11y_url)
      end
    end
  end
end
