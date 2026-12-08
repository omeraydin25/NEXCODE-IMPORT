# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::ObservabilityController, feature_category: :observability do
  include ContentSecurityPolicyHelpers

  let(:group) { create(:group, :public) }
  let(:user) { create(:user, maintainer_of: group) }

  before do
    sign_in(user)
  end

  shared_examples 'redirects to 404' do
    it 'returns 404' do
      subject

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe 'GET #show' do
    subject(:observability_page) { get group_observability_path(group, 'alerts') }

    before do
      stub_feature_flags(observability_sass_features: group)
      allow(Observability::O11yToken).to receive(:generate_tokens).and_return({ 'testToken' => 'value' })
      allow_next_instance_of(Observability::ObservabilityPresenter) do |instance|
        allow(instance).to receive(:auth_tokens).and_return({ 'test_token' => 'value' })
      end
    end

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

    context 'when the group has observability settings' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      subject(:services_page) { get group_observability_path(group, 'services') }

      it 'renders the show template and exposes a presenter with the group o11y url' do
        services_page

        expect(response).to render_template(:show)
        expect(assigns(:data)).to be_a(Observability::ObservabilityPresenter)
        expect(assigns(:data).to_h).to include(
          path: 'services',
          o11y_url: 'https://observability.example.com'
        )
      end

      context 'when checking iframe partial markup' do
        before do
          services_page
        end

        it_behaves_like 'renders observability iframe'
      end

      it 'tracks the visit_group_observability_dashboard internal event', :clean_gitlab_redis_shared_state do
        expect { services_page }
          .to trigger_internal_events('visit_group_observability_dashboard')
          .with(user: user, namespace: group, additional_properties: { label: 'services' },
            category: 'Groups::ObservabilityController')
          .and increment_usage_metrics(
            'redis_hll_counters.count_distinct_user_id_from_visit_group_observability_dashboard_monthly',
            'redis_hll_counters.count_distinct_user_id_from_visit_group_observability_dashboard_weekly'
          )
      end
    end

    context 'when the group has no observability settings' do
      subject(:services_page) { get group_observability_path(group, 'services') }

      it 'renders the show template with a nil o11y url' do
        services_page

        expect(response).to render_template(:show)
        expect(assigns(:data).to_h).to include(path: 'services', o11y_url: nil)
      end
    end

    context 'when the group is covered by a parent group setting' do
      let_it_be(:parent) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: parent) }
      let_it_be(:parent_developer) { create(:user) }
      let_it_be(:subgroup_owner) { create(:user) }
      let_it_be(:parent_o11y_url) { 'https://parent-observability.example.com' }
      let_it_be(:parent_setting) do
        create(:observability_group_o11y_setting, group: parent, o11y_service_url: parent_o11y_url)
      end

      let(:frame_src_values) { find_csp_directive('frame-src', header: response.headers['Content-Security-Policy']) }

      before_all do
        parent.add_developer(parent_developer)
        subgroup.add_owner(subgroup_owner)
      end

      before do
        stub_feature_flags(observability_sass_features: parent, observability_per_user_bff_auth: parent)
      end

      context 'when a parent group developer opens the subgroup portal page' do
        before do
          sign_in(parent_developer)
        end

        it 'renders the parent tenant and allows it as a frame source', :aggregate_failures do
          get group_observability_path(subgroup, 'services')

          expect(response).to have_gitlab_http_status(:ok)
          expect(response).to render_template(:show)
          expect(assigns(:data).to_h).to include(path: 'services', o11y_url: parent_o11y_url)
          expect(frame_src_values).to include("'self'", parent_o11y_url)
        end

        it 'builds the presenter with the parent group' do
          expect(Observability::ObservabilityPresenter).to receive(:new)
            .with(parent, 'services', query_params: {}, include_auth_tokens: false).and_call_original

          get group_observability_path(subgroup, 'services')
        end

        it 'exposes the session endpoint when the BFF flag is enabled for the parent group' do
          get group_observability_path(subgroup, 'services')

          expect(assigns(:session_endpoint)).to eq(group_observability_session_path(subgroup))
        end

        it 'does not expose the session endpoint when the BFF flag is enabled only for the subgroup' do
          stub_feature_flags(observability_per_user_bff_auth: subgroup)

          get group_observability_path(subgroup, 'services')

          expect(assigns(:session_endpoint)).to be_nil
        end

        it 'tracks the visit against the subgroup being viewed', :clean_gitlab_redis_shared_state do
          expect { get group_observability_path(subgroup, 'services') }
            .to trigger_internal_events('visit_group_observability_dashboard')
            .with(user: parent_developer, namespace: subgroup, additional_properties: { label: 'services' },
              category: 'Groups::ObservabilityController')
        end
      end

      context 'when a subgroup-only owner opens the subgroup portal page' do
        before do
          # Enabled for the subgroup too, so only the permission check can refuse them.
          stub_feature_flags(observability_sass_features: [parent, subgroup], observability_per_user_bff_auth: false)
          sign_in(subgroup_owner)
        end

        where(:format) { [:html, :json] }

        with_them do
          it 'returns 404' do
            get group_observability_path(subgroup, 'services', format: format)

            expect(response).to have_gitlab_http_status(:not_found)
          end
        end
      end
    end

    context 'with an invalid path parameter' do
      context 'with HTML format' do
        subject(:invalid_path_page) { get group_observability_path(group, 'invalid-path') }

        it_behaves_like 'redirects to 404'

        it 'does not track the visit_group_observability_dashboard internal event' do
          expect { invalid_path_page }.not_to trigger_internal_events('visit_group_observability_dashboard')
        end
      end

      context 'with JSON format' do
        subject { get group_observability_path(group, 'invalid-path', format: :json) }

        it_behaves_like 'redirects to 404'
      end
    end

    context 'with JSON format' do
      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      subject(:get_json) { get group_observability_path(group, 'services', format: :json) }

      context 'when group has no observability settings' do
        let!(:observability_setting) { nil }

        it 'returns JSON with nil o11y_url' do
          get_json

          expect(json_response).to include('o11y_url' => nil, 'path' => 'services')
        end
      end
    end

    context 'with the per-user BFF flag' do
      using RSpec::Parameterized::TableSyntax

      let!(:observability_setting) do
        create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://observability.example.com')
      end

      let(:shared_tokens_json) { { 'auth_tokens' => { 'test_token' => 'value' } } }
      let(:session_endpoint_attr) { %(data-session-endpoint="#{group_observability_session_path(group)}") }

      subject(:get_json) { get group_observability_path(group, 'services', format: :json) }

      where(:bff_enabled, :expected_auth_tokens, :rendered_attr, :omitted_attr) do
        false | lazy { shared_tokens_json } | 'data-auth-tokens-test-token="value"' | 'data-session-endpoint'
        true  | {}                          | lazy { session_endpoint_attr }        | 'data-auth-tokens'
      end

      with_them do
        before do
          stub_feature_flags(observability_per_user_bff_auth: bff_enabled && group)
        end

        it 'returns the JSON structure with shared auth tokens only when the flag is off', :aggregate_failures do
          get_json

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
          get group_observability_path(group, 'services')

          expect(response.body).to include(rendered_attr)
          expect(response.body).not_to include(omitted_attr)
        end
      end
    end

    context 'with sub-path routing' do
      # One representative per distinct routing shape: single-segment, two-segment static,
      # two-segment parametric, three-segment static, three-segment parametric.
      # Title inheritance and full path coverage are the presenter's responsibility.
      {
        'alerts' => s_('Observability|Alerts'),
        'alerts/edit' => s_('Observability|Alerts'),
        'dashboard/my-dashboard' => s_('Observability|Dashboard'),
        'messaging-queues/kafka/detail' => s_('Observability|Messaging queues'),
        'services/my-service/top-level-operations' => s_('Observability|Services')
      }.each do |sub_path, expected_title|
        it "routes #{sub_path} to the controller and resolves the correct title" do
          get group_observability_path(group, sub_path)

          expect(response).to have_gitlab_http_status(:ok)
          expect(assigns(:data).title).to eq(expected_title)
          expect(assigns(:data).to_h[:path]).to eq(sub_path)
        end
      end

      context 'with bare top-level-only prefixes (sub-path required)' do
        where(:bare_path) do
          ['infrastructure-monitoring']
        end

        with_them do
          it 'returns 404' do
            get group_observability_path(group, bare_path)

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
            get "/groups/#{group.full_path}/-/observability/#{url_suffix}"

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
          get group_observability_path(group, 'alerts')

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'with query parameter forwarding' do
      it 'forwards allowed params and strips disallowed ones' do
        get group_observability_path(group, 'alerts', ruleId: 'abc-123', evil: 'bad', tab: 'overview')

        expect(assigns(:data).to_h[:query_params]).to eq({ 'ruleId' => 'abc-123', 'tab' => 'overview' })
      end

      it 'drops all params when the query string exceeds 10000 bytes' do
        get group_observability_path(group, 'alerts', ruleId: 'abc-123', search: 'x' * 10_001)

        expect(assigns(:data).to_h[:query_params]).to eq({})
      end

      it 'includes query_params in the JSON response' do
        get group_observability_path(group, 'alerts', format: :json, ruleId: 'abc-123', tab: 'overview')

        expect(json_response['query_params']).to eq({ 'ruleId' => 'abc-123', 'tab' => 'overview' })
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
        get group_path(group)
        find_csp_directive('frame-src', header: response.headers['Content-Security-Policy'])
      end

      it 'does not modify frame-src directive' do
        expect(frame_src_values).to match_array(baseline_frame_src_values)
      end
    end

    context 'when group has no observability settings' do
      before do
        get group_observability_path(group, 'services')
      end

      it_behaves_like 'does not modify frame-src directive'
    end

    context 'when switching between groups with different observability settings' do
      let(:group_with_different_o11y) { create(:group, :public) }
      let(:o11y_url) { 'https://observability.example.com' }
      let(:o11y_url_2) { 'https://observability.example.com/2' }

      before do
        group_with_different_o11y.add_maintainer(user)
        stub_feature_flags(observability_sass_features: group_with_different_o11y)
        create(:observability_group_o11y_setting, group: group_with_different_o11y, o11y_service_url: o11y_url_2)
        allow(Observability::O11yToken).to receive(:generate_tokens).and_return({ 'testToken' => 'value' })

        get group_observability_path(group_with_different_o11y, 'services')
      end

      it 'adds o11y_service_url to frame-src directive' do
        frame_src_values = find_csp_directive('frame-src', header: csp_header)
        expect(frame_src_values).to include("'self'", o11y_url_2)

        get group_observability_path(group, 'services')

        frame_src_values = find_csp_directive('frame-src', header: csp_header)
        expect(frame_src_values).not_to include(o11y_url)
        expect(frame_src_values).to include("'self'", o11y_url_2)
      end
    end
  end
end
