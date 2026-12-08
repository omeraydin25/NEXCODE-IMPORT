# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Security::SecretDetection::ValidityChecks, feature_category: :secret_detection do
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:leaked_pat) { create(:personal_access_token) }

  let(:service_class) { Security::SecretDetection::ValidityChecks::VerifyRawTokensService }
  let(:url) { "/secret_detection/validity_checks_raw_token?auth_project_id=#{project.id}" }
  let(:tokens) do
    [
      { id: '1', token_type: 'gitlab_personal_access_token', raw_token: leaked_pat.token },
      { id: '2', token_type: 'not_a_rule', raw_token: 'value' }
    ]
  end

  let(:params) { { client_name: 'tokinator', tokens: tokens } }

  def request_verify(as: user)
    post api(url, as), params: params, as: :json
  end

  before do
    stub_licensed_features(secret_detection_validity_checks: true)
  end

  it 'returns a result per token', :aggregate_failures do
    request_verify

    expect(response).to have_gitlab_http_status(:ok)
    expect(json_response['results']).to eq([
      { 'id' => '1', 'token_type' => 'gitlab_personal_access_token', 'status' => 'active' },
      { 'id' => '2', 'token_type' => 'not_a_rule', 'error' => 'unsupported_token_type' }
    ])
  end

  it 'hands the caller, the project, the tokens, the client name and the organization to the service' do
    expect(service_class).to receive(:new).with(
      current_user: user,
      project: project,
      tokens: match_array(tokens.map { |token| hash_including(token.stringify_keys) }),
      client_name: 'tokinator',
      organization_id: user.organization_id
    ).and_call_original

    request_verify
  end

  it 'accepts the project path and the parameter in the body' do
    post api('/secret_detection/validity_checks_raw_token', user),
      params: params.merge(auth_project_id: project.full_path), as: :json

    expect(response).to have_gitlab_http_status(:ok)
  end

  it 'presents retry_after only on results that carry it' do
    results = [
      { id: '1', token_type: 'test_partner_token', error: 'rate_limited', retry_after: 60 },
      { id: '2', token_type: 'test_partner_token', error: 'partner_call_cap_reached' }
    ]
    allow_next_instance_of(service_class) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: { results: results }))
    end

    request_verify

    expect(json_response['results']).to eq(results.map(&:stringify_keys))
  end

  it 'maps a not found response to 404' do
    allow_next_instance_of(service_class) do |service|
      allow(service).to receive(:execute).and_return(ServiceResponse.error(message: 'Not found', reason: :not_found))
    end

    request_verify

    expect(response).to have_gitlab_http_status(:not_found)
  end

  describe 'callers without the ability' do
    where(:acting_user) { [ref(:reporter), ref(:guest), ref(:non_member)] }

    with_them do
      it 'is not found and does not count toward the rate limits', :aggregate_failures do
        expect(::Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)

        request_verify(as: acting_user)

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  it 'is not found for a project that does not exist' do
    post api("/secret_detection/validity_checks_raw_token?auth_project_id=#{non_existing_record_id}", user),
      params: params, as: :json

    expect(response).to have_gitlab_http_status(:not_found)
  end

  it 'is not found without the project parameter' do
    post api('/secret_detection/validity_checks_raw_token', user), params: params, as: :json

    expect(response).to have_gitlab_http_status(:not_found)
  end

  context 'when the feature flag is enabled for a different project' do
    before do
      stub_feature_flags(validity_checks_raw_token_api: build_stubbed(:project))
    end

    it 'returns not found without calling the service', :aggregate_failures do
      expect(service_class).not_to receive(:new)

      request_verify

      expect(response).to have_gitlab_http_status(:not_found)
    end

    context 'with a malformed request' do
      let(:tokens) { [] }

      it 'returns not found rather than bad request' do
        request_verify

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  context 'when the feature flag is enabled for the acting project only' do
    before do
      stub_feature_flags(validity_checks_raw_token_api: project)
    end

    it 'returns ok' do
      request_verify

      expect(response).to have_gitlab_http_status(:ok)
    end
  end

  it 'is not found when validity checks are not licensed' do
    stub_licensed_features(secret_detection_validity_checks: false)

    request_verify

    expect(response).to have_gitlab_http_status(:not_found)
  end

  context 'on GitLab.com', :saas do
    before do
      stub_saas_features(gitlab_com_subscriptions: true)
      stub_ee_application_setting(should_check_namespace_plan: true)
      create(:gitlab_subscription, namespace: group, hosted_plan: create(plan), trial: trial,
        trial_starts_on: Date.current, trial_ends_on: 1.week.from_now)
    end

    where(:case_name, :plan, :trial, :expected_status) do
      [
        ['Ultimate', :ultimate_plan, false, :ok],
        ['an Ultimate trial', :ultimate_trial_plan, true, :not_found],
        ['the Open Source Program', :opensource_plan, false, :not_found]
      ]
    end

    with_them do
      it 'requires the project to be under a paid Ultimate namespace' do
        request_verify

        expect(response).to have_gitlab_http_status(expected_status)
      end
    end
  end

  describe 'API log' do
    where(:case_name, :build_tokens, :expected_status) do
      [
        ['a well-formed batch', ->(raw) { [{ id: '1', token_type: 'x', raw_token: raw }] }, :ok],
        ['a raw value in the id', ->(raw) { [{ id: raw, token_type: 'x', raw_token: 'y' }] }, :ok],
        ['a raw value under another key', ->(raw) { [{ id: '1', token_type: 'x', value: raw }] }, :bad_request],
        ['bare raw values', ->(raw) { [raw] }, :bad_request]
      ]
    end

    with_them do
      let(:tokens) { build_tokens.call(leaked_pat.token) }

      it 'omits the tokens', :aggregate_failures do
        logged = nil
        expect(::API::API::LOGGER).to receive(:info)
          .with(include(params: include('tokens' => '[FILTERED]'))) { |payload| logged = payload }

        request_verify

        expect(response).to have_gitlab_http_status(expected_status)
        expect(logged.to_json).not_to include(leaked_pat.token)
      end
    end
  end

  context 'when unauthenticated' do
    it 'returns unauthorized' do
      request_verify(as: nil)

      expect(response).to have_gitlab_http_status(:unauthorized)
    end
  end

  it 'is forbidden for a token without the api scope' do
    token = create(:personal_access_token, user: user, scopes: %w[read_api])

    post api(url, personal_access_token: token), params: params, as: :json

    expect(response).to have_gitlab_http_status(:forbidden)
  end

  it 'looks up a raw value without its surrounding whitespace' do
    params[:tokens] = [{ id: '1', token_type: 'gitlab_personal_access_token', raw_token: " #{leaked_pat.token}\n" }]

    request_verify

    expect(json_response['results']).to contain_exactly(include('id' => '1', 'status' => 'active'))
  end

  it_behaves_like 'authorizing granular token permissions', :verify_secret_detection_raw_token do
    let(:boundary_object) { project }
    let(:request) { post api(url, personal_access_token: pat), params: params, as: :json }
  end

  context 'when rate limited' do
    where(:rule, :scope) do
      [
        [:validity_checks_raw_token_api, { user: ref(:user) }],
        [:validity_checks_raw_token_namespace_api, { namespace: ref(:group) }]
      ]
    end

    with_them do
      before do
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(anything, user, rule, scope: scope).and_return(true)
      end

      it 'returns too many requests with a retry hint and does not verify tokens', :aggregate_failures do
        expect(service_class).not_to receive(:new)

        request_verify

        expect(response).to have_gitlab_http_status(:too_many_requests)
        expect(response.headers['Retry-After']).to eq(60)
        expect(response.headers['RateLimit-Name']).to eq(rule.to_s)
      end
    end
  end

  describe 'rate limit logging and scope' do
    let_it_be(:other_user) { create(:user, developer_of: project) }
    let_it_be(:other_project) { create(:project, :private, developers: user) }

    let(:current_user) { user }

    it_behaves_like 'rate limited endpoint', rate_limit_key: :validity_checks_raw_token_api do
      def request
        request_verify
      end

      def request_with_second_scope
        request_verify(as: other_user)
      end
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :validity_checks_raw_token_namespace_api do
      def request
        request_verify
      end

      def request_with_second_scope
        post api("/secret_detection/validity_checks_raw_token?auth_project_id=#{other_project.id}", user),
          params: params, as: :json
      end
    end
  end

  context 'with an invalid client name' do
    let(:params) { { tokens: tokens }.merge(client_name_param) }

    where(:case_name, :client_name_param) do
      [
        ['no client name', {}],
        ['a null client name', { client_name: nil }],
        ['a blank client name', { client_name: '' }],
        ['a client name over the length limit', { client_name: 'a' * 65 }],
        ['a client name with a space', { client_name: 'tokinator scanner' }],
        ['a client name with a trailing newline', { client_name: "tokinator\n" }]
      ]
    end

    with_them do
      it 'returns bad request without calling the service', :aggregate_failures do
        expect(service_class).not_to receive(:new)

        request_verify

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end
  end

  context 'with tokens in the query string' do
    it 'returns bad request without calling the service', :aggregate_failures do
      expect(service_class).not_to receive(:new)

      post api("#{url}&#{{ tokens: tokens }.to_query}", user), params: { client_name: 'tokinator' }, as: :json

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to eq('400 Bad request - tokens must be sent in the request body')
    end
  end

  context 'with invalid batches' do
    where(:case_name, :tokens) do
      [
        ['an empty batch', []],
        ['a null batch', nil],
        ['more tokens than allowed', Array.new(101) { |i| { id: i.to_s, token_type: 'x', raw_token: 'y' } }],
        ['a raw token over the length limit', [{ id: '1', token_type: 'x', raw_token: 'a' * 4097 }]],
        ['a token missing its id', [{ token_type: 'x', raw_token: 'y' }]],
        ['a blank id', [{ id: '', token_type: 'x', raw_token: 'y' }]],
        ['a blank token type', [{ id: '1', token_type: '', raw_token: 'y' }]],
        ['a blank raw token', [{ id: '1', token_type: 'x', raw_token: '' }]],
        ['a null raw token', [{ id: '1', token_type: 'gitlab_deploy_token', raw_token: nil }]],
        ['elements that are not objects', ['x']],
        ['duplicate ids', [{ id: '1', token_type: 'x', raw_token: 'y' }, { id: '1', token_type: 'x', raw_token: 'z' }]]
      ]
    end

    with_them do
      it 'returns bad request without calling the service', :aggregate_failures do
        expect(service_class).not_to receive(:new)

        request_verify

        expect(response).to have_gitlab_http_status(:bad_request)
      end
    end
  end
end
