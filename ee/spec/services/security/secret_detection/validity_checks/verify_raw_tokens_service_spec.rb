# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::ValidityChecks::VerifyRawTokensService, feature_category: :secret_detection do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:active_pat) { create(:personal_access_token) }

  let(:user) { developer }
  let(:acting_project) { project }
  let(:organization_id) { nil }
  let(:tokens) do
    [
      { id: '1', token_type: 'gitlab_personal_access_token', raw_token: active_pat.token },
      { id: '2', token_type: 'gitlab_personal_access_token', raw_token: 'not-in-the-database' },
      { id: '3', token_type: 'not_a_rule', raw_token: 'value' }
    ]
  end

  subject(:result) do
    described_class.new(
      current_user: user, project: acting_project, tokens: tokens, client_name: 'tokinator',
      organization_id: organization_id
    ).execute
  end

  before do
    stub_licensed_features(secret_detection_validity_checks: true)
  end

  it 'returns one result per id, without raw values', :aggregate_failures do
    expect(result).to be_success
    expect(result.payload[:results]).to eq([
      { id: '1', token_type: 'gitlab_personal_access_token', status: 'active' },
      { id: '2', token_type: 'gitlab_personal_access_token', status: 'unknown' },
      { id: '3', token_type: 'not_a_rule', error: 'unsupported_token_type' }
    ])
    expect(result.payload.to_json).not_to include(active_pat.token)
  end

  it 'verifies each token type in one call' do
    expect_next_instance_of(Security::SecretDetection::ValidityChecks::GitlabTokenVerifier) do |verifier|
      expect(verifier).to receive(:verify)
        .with('gitlab_personal_access_token', [active_pat.token, 'not-in-the-database']).once.and_call_original
      expect(verifier).to receive(:verify).with('not_a_rule', ['value']).once.and_call_original
    end

    result
  end

  context 'with partner tokens' do
    let(:partner_types) { %w[test_partner_token other_partner_token] }
    let(:tokens) do
      [
        { id: '1', token_type: 'gitlab_personal_access_token', raw_token: active_pat.token },
        { id: '2', token_type: 'test_partner_token', raw_token: 'not-a-real-token' },
        { id: '3', token_type: 'other_partner_token', raw_token: 'not-a-real-token-either' }
      ]
    end

    before do
      allow(Security::SecretDetection::ValidityChecks::PartnerTokenVerifier)
        .to receive(:supported_token_type?) { |token_type| partner_types.include?(token_type) }
    end

    it 'counts vendor calls against the caller and the top-level group' do
      expect(Security::SecretDetection::ValidityChecks::VendorRateLimit)
        .to receive(:new).with(user: developer, namespace: group).and_call_original

      result
    end

    it 'verifies them with one partner verifier, so its per-request limits span every type', :aggregate_failures do
      expect_next_instance_of(Security::SecretDetection::ValidityChecks::PartnerTokenVerifier) do |verifier|
        expect(verifier).to receive(:verify).with('test_partner_token', ['not-a-real-token'])
          .and_return('not-a-real-token' => { status: 'active' })
        expect(verifier).to receive(:verify).with('other_partner_token', ['not-a-real-token-either'])
          .and_return('not-a-real-token-either' => { error: 'partner_call_cap_reached' })
      end

      expect(result.payload[:results]).to eq([
        { id: '1', token_type: 'gitlab_personal_access_token', status: 'active' },
        { id: '2', token_type: 'test_partner_token', status: 'active' },
        { id: '3', token_type: 'other_partner_token', error: 'partner_call_cap_reached' }
      ])
    end
  end

  it 'does not persist a token status', :aggregate_failures do
    expect { result }.not_to change { Vulnerabilities::FindingTokenStatus.count + Security::FindingTokenStatus.count }
    expect(result).to be_success
  end

  describe 'audit event' do
    it 'records one event per request with outcome counts by token type' do
      expect(::Gitlab::Audit::Auditor).to receive(:audit).once.with(
        name: 'secret_detection_raw_tokens_verified',
        author: developer,
        scope: project,
        target: project,
        message: 'Verified raw tokens with validity checks',
        additional_details: {
          client_name: 'tokinator',
          token_count: 3,
          outcomes: {
            'gitlab_personal_access_token' => { 'active' => 1, 'unknown' => 1 },
            'unsupported' => { 'unsupported_token_type' => 1 }
          }
        }
      ).and_call_original

      result
    end

    context 'when audit events are licensed' do
      let(:tokens) do
        super() + [{ id: '4', token_type: 'value-pasted-into-the-type', raw_token: 'raw-value-with-a-pasted-type' }]
      end

      let(:project_audit_events) { AuditEvents::ProjectAuditEvent.where(project_id: project.id) }

      before do
        stub_licensed_features(secret_detection_validity_checks: true, audit_events: true)
      end

      it 'stores the event on the project without token values or caller-supplied token types', :aggregate_failures do
        expect { result }.to change { project_audit_events.count }.by(1)

        expect(project_audit_events.last.details.to_json).not_to include(
          active_pat.token, 'not-in-the-database', 'raw-value-with-a-pasted-type', 'value-pasted-into-the-type'
        )
      end
    end
  end

  describe 'request log' do
    let(:organization_id) { project.organization_id }

    before do
      allow(::Gitlab::AppJsonLogger).to receive(:info).and_call_original
    end

    it 'logs one line with the caller, its scope, the token types and outcome counts' do
      result

      expect(::Gitlab::AppJsonLogger).to have_received(:info).once.with({
        Labkit::Fields::LOG_MESSAGE => 'Raw-token validity check request',
        Labkit::Fields::CLASS_NAME => described_class.name,
        Labkit::Fields::GL_USER_ID => developer.id,
        Labkit::Fields::GL_PROJECT_ID => project.id,
        Labkit::Fields::GL_ROOT_NAMESPACE_ID => group.id,
        Labkit::Fields::GL_ORGANIZATION_ID => project.organization_id,
        'declared_client_name' => 'tokinator',
        'token_count' => 3,
        'token_types' => %w[gitlab_personal_access_token unsupported],
        'outcome_counts' => { 'active' => 1, 'unknown' => 1, 'unsupported_token_type' => 1 }
      })
    end

    context 'when token types share an outcome' do
      let(:tokens) { super() + [{ id: '4', token_type: 'gitlab_deploy_token', raw_token: 'not-a-deploy-token' }] }

      it 'sums the outcome across token types' do
        result

        expect(::Gitlab::AppJsonLogger).to have_received(:info).once.with(hash_including(
          'outcome_counts' => { 'active' => 1, 'unknown' => 2, 'unsupported_token_type' => 1 }
        ))
      end
    end
  end

  it 'accepts a role inherited from the group' do
    user = create(:user, maintainer_of: group)

    service = described_class.new(
      current_user: user, project: project, tokens: tokens, client_name: 'tokinator', organization_id: nil
    )

    expect(service.execute).to be_success
  end

  shared_examples 'a denied request' do
    it 'is not found, verifies nothing and records no audit event or log line', :aggregate_failures do
      expect(Security::SecretDetection::ValidityChecks::GitlabTokenVerifier).not_to receive(:new)
      expect(::Gitlab::Audit::Auditor).not_to receive(:audit)
      expect(::Gitlab::AppJsonLogger).not_to receive(:info)
        .with(hash_including(Labkit::Fields::LOG_MESSAGE => 'Raw-token validity check request'))

      expect(result).to be_error
      expect(result.reason).to eq(:not_found)
    end
  end

  context 'with callers the endpoint is not for' do
    let_it_be(:reporter) { create(:user, reporter_of: project) }
    let_it_be(:outsider) { create(:user) }
    let_it_be(:other_project) { create(:project) }

    where(:case_name, :user, :acting_project) do
      [
        ['a reporter', ref(:reporter), ref(:project)],
        ['a user outside the project', ref(:outsider), ref(:project)],
        ['a developer of another project', ref(:developer), ref(:other_project)],
        ['no user', nil, ref(:project)],
        ['no project', ref(:developer), nil]
      ]
    end

    with_them do
      it_behaves_like 'a denied request'
    end
  end

  context 'when validity checks are not licensed' do
    before do
      stub_licensed_features(secret_detection_validity_checks: false)
    end

    it_behaves_like 'a denied request'
  end
end
