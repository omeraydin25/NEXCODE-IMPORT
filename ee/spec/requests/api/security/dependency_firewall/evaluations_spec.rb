# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Security::DependencyFirewall::Evaluations, :clean_gitlab_redis_cache,
  feature_category: :dependency_firewall do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be_with_reload(:project) { create(:project, :private, group: group) }
  let_it_be(:user) { create(:user, reporter_of: project) }
  let_it_be(:pat) { create(:personal_access_token, user: user, scopes: %w[api]) }

  let(:path) { "/projects/#{project.id}/dependency_firewall/evaluate" }
  let(:params) { { ecosystem: 'npm', name: 'lodash', version: '4.17.21' } }

  # Mirrors the helper in evaluate_package_service_spec.rb.
  def create_firewall_policy(rules:, name: 'df-policy', enforcement_type: 'enforced', project: self.project)
    policy_config = create(:security_orchestration_policy_configuration, project: project)

    policy = create(:security_policy, :dependency_firewall_policy,
      security_orchestration_policy_configuration: policy_config,
      name: name,
      policy_index: 0,
      linked_projects: [project],
      content: {
        name: name,
        enabled: true,
        enforcement_type: enforcement_type,
        rules: rules,
        bypass_settings: { users: [], access_tokens: [] }
      })

    rules.each_with_index do |rule_hash, index|
      create(:dependency_firewall_policy_rule,
        security_policy: policy,
        rule_index: index,
        type: Security::DependencyFirewallPolicyRule.types[rule_hash[:type]],
        content: rule_hash.except(:type))
    end
  end

  def stub_licences_for(package)
    allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
      allow(svc).to receive(:execute).and_return(package)
    end
  end

  before do
    stub_licensed_features(dependency_firewall: true)
    stub_saas_features(dependency_firewall: true)
    settings = group.namespace_settings || group.create_namespace_settings!
    settings.update!(dependency_firewall_enabled: true)
  end

  context 'when a policy denies the package' do
    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'returns the blocked outcome and its reason' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('blocked')
      expect(json_response['reason']).to include('df-policy')
    end

    # The reason the transport is REST rather than GraphQL: GraphQL's authenticator refuses job
    # tokens by design, so CI could not call it without widening a platform guarantee.
    it 'accepts a CI job token' do
      pipeline = create(:ci_pipeline, project: project)
      job = create(:ci_build, :running, pipeline: pipeline, project: project, user: user)

      post api(path, job_token: job.token), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('blocked')
    end

    # Refused by Ci::JobToken::Scope before the endpoint runs, which is what the
    # `job_token_policies` route setting buys without any code of our own.
    it 'refuses a job token from a project outside the token scope' do
      other_project = create(:project, :private)
      pipeline = create(:ci_pipeline, project: other_project)
      job = create(:ci_build, :running, pipeline: pipeline, project: other_project, user: user)

      post api(path, job_token: job.token), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['message']).to include('job token not allowed')
    end

    # The allowlist is not enough on its own. :read_package is public on a public project, so
    # without the self-referential check an inbound allowlist entry would let another project's
    # pipeline read this project's policy verdicts, and the verdict names the policy.
    it 'refuses an allowlisted job token from another project' do
      public_project = create(:project, :public)
      other_project = create(:project, :private)
      create(:ci_job_token_project_scope_link,
        source_project: public_project, target_project: other_project, direction: :inbound,
        job_token_policies: [:read_packages], default_permissions: false)
      pipeline = create(:ci_pipeline, project: other_project)
      job = create(:ci_build, :running, pipeline: pipeline, project: other_project,
        user: create(:user))

      post api("/projects/#{public_project.id}/dependency_firewall/evaluate", job_token: job.token),
        params: params

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['message']).to include('can only evaluate packages for its own project')
    end

    it 'refuses an anonymous request' do
      post api(path), params: params

      expect(response).to have_gitlab_http_status(:unauthorized)
    end

    it 'returns not found for a caller with no access to the project' do
      other_pat = create(:personal_access_token, user: create(:user), scopes: %w[api])

      post api(path, personal_access_token: other_pat), params: params

      expect(response).to have_gitlab_http_status(:not_found)
    end

    # The firewall evaluates dependencies fetched from upstream registries, so the setting that
    # governs whether the project hosts packages on GitLab must not gate it. Before the dedicated
    # permission, the packages_disabled veto on :read_package made this a 403 for every role.
    it 'evaluates for a project with the package registry disabled' do
      project.update!(packages_enabled: false)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('blocked')
    end

    it 'refuses a guest' do
      guest_pat = create(:personal_access_token, user: create(:user, guest_of: project), scopes: %w[api])

      post api(path, personal_access_token: guest_pat), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    # :read_package is public on a public project; the dedicated permission is membership-gated,
    # so a verdict (which names the policy that produced it) is not readable by arbitrary callers.
    it 'refuses a non-member on a public project' do
      public_project = create(:project, :public, group: group)
      non_member_pat = create(:personal_access_token, user: create(:user), scopes: %w[api])

      post api("/projects/#{public_project.id}/dependency_firewall/evaluate",
        personal_access_token: non_member_pat), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'returns not found when the feature flag is disabled' do
      stub_feature_flags(dependency_firewall_access: false)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'rejects a blank name before evaluating' do
      post api(path, personal_access_token: pat), params: params.merge(name: '')

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to include('Package name cannot be blank')
    end

    it 'rejects a blank version before evaluating' do
      post api(path, personal_access_token: pat), params: params.merge(version: '')

      expect(response).to have_gitlab_http_status(:bad_request)
      expect(json_response['message']).to include('Package version cannot be blank')
    end

    it 'rejects an ecosystem outside the supported values' do
      post api(path, personal_access_token: pat), params: params.merge(ecosystem: 'not-real')

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    context 'with a pass-through ecosystem' do
      using RSpec::Parameterized::TableSyntax

      # Named coordinates only need to be plausible: the license fetch is stubbed, so the
      # firewall reaches PolicyEvaluator and the deny-MIT rule drives the blocked verdict.
      where(:ecosystem, :name, :version) do
        'composer' | 'monolog/monolog'          | '2.9.1'
        'conan'    | 'openssl'                  | '3.2.0'
        'golang'   | 'github.com/gin-gonic/gin' | 'v1.9.1'
        'nuget'    | 'Newtonsoft.Json'          | '13.0.3'
        'cargo'    | 'serde'                    | '1.0.203'
        'swift'    | 'github.com/vapor/vapor'   | '4.92.0'
        'pub'      | 'http'                     | '1.2.1'
      end

      with_them do
        it 'accepts and evaluates the ecosystem' do
          post api(path, personal_access_token: pat),
            params: { ecosystem: ecosystem, name: name, version: version }

          expect(response).to have_gitlab_http_status(:ok)
          expect(json_response['outcome']).to eq('blocked')
        end
      end
    end

    it 'rejects an operation outside the two supported values' do
      post api(path, personal_access_token: pat), params: params.merge(operation: 'push')

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    # The audit operation label is the observable difference between the two operations, so it is
    # what proves the attribute reached the evaluation rather than being dropped at the transport.
    context 'with the audit licence enabled' do
      before do
        stub_licensed_features(dependency_firewall: true, audit_events: true)
      end

      it 'records an upload evaluation as a package upload', :aggregate_failures do
        post api(path, personal_access_token: pat), params: params.merge(operation: 'upload')

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['outcome']).to eq('blocked')
        expect(AuditEvents::ProjectAuditEvent.last.details[:operation]).to eq('package upload')
      end

      it 'records an evaluation without an operation as a package download', :aggregate_failures do
        post api(path, personal_access_token: pat), params: params

        expect(response).to have_gitlab_http_status(:ok)
        expect(AuditEvents::ProjectAuditEvent.last.details[:operation]).to eq('package download')
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_dependency_firewall_evaluation do
      let(:boundary_object) { project }
      let(:request) do
        post api(path, personal_access_token: pat), params: params
      end
    end
  end

  context 'when rate limited' do
    let_it_be(:other_project) { create(:project, :private, group: group) }
    let(:current_user) { user }

    before_all do
      other_project.add_reporter(user)
    end

    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    def request
      post api(path, personal_access_token: pat), params: params
    end

    # A second project proves the limit is scoped per project, not per caller alone.
    def request_with_second_scope
      post api("/projects/#{other_project.id}/dependency_firewall/evaluate",
        personal_access_token: pat), params: params
    end

    it_behaves_like 'rate limited endpoint', rate_limit_key: :dependency_firewall_evaluation
  end

  context 'when a warn-mode policy matches the package' do
    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }],
        enforcement_type: 'warn')
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'returns the warned outcome' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('warned')
    end
  end

  context 'when an evaluated policy matches nothing' do
    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'GPL-3.0' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'returns the allowed outcome with no reason' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('allowed')
      expect(json_response['reason']).to be_nil
    end
  end

  context 'when the firewall is not enforced for the project' do
    before do
      settings = group.namespace_settings || group.create_namespace_settings!
      settings.update!(dependency_firewall_enabled: false)
    end

    it 'returns 422 with the not-enforced code' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
      expect(json_response['code']).to eq('dependency_firewall_not_enforced')
    end
  end

  # The licence is checked inside the service rather than at the transport layer, and it answers
  # 422 rather than the 404 the feature flag produces: an unlicensed project is a project where the
  # firewall is off, not a project where this endpoint does not exist.
  context 'when the licensed feature is unavailable' do
    before do
      stub_licensed_features(dependency_firewall: false)
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'returns 422 without evaluating the package' do
      expect(::Security::DependencyFirewall::EnforcementService).not_to receive(:firewall_check)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
      expect(json_response['code']).to eq('dependency_firewall_not_enforced')
    end
  end

  context 'when a package_version rule denies a version range' do
    using RSpec::Parameterized::TableSyntax

    before do
      create_firewall_policy(rules: [{ type: 'package_version', denied: [{ name: rule_name, version: range }] }])
      stub_licences_for([])
    end

    where(:ecosystem, :name, :rule_name, :range, :version, :outcome) do
      'npm'    | 'lodash'          | 'lodash'          | '>=4.0.0 <4.17.21'   | '4.17.20' | 'blocked'
      'npm'    | 'lodash'          | 'lodash'          | '>=4.0.0 <4.17.21'   | '4.17.21' | 'allowed'
      'maven'  | 'org.example:lib' | 'org.example/lib' | '>=1.0.0 <2.0.0'     | '1.5.0'   | 'blocked'
      'maven'  | 'org.example:lib' | 'org.example/lib' | '>=1.0.0 <2.0.0'     | '2.0.0'   | 'allowed'
      'golang' | 'github.com/a/b'  | 'github.com/a/b'  | '>=1.9.0'            | 'v1.9.1'  | 'blocked'
      'npm'    | 'my-lib'          | 'my-lib'          | '>=1.0.2, <=1.0.5'   | '1.0.3'   | 'blocked'
      'npm'    | 'my-lib'          | 'my-lib'          | '>=1.0.2, <=1.0.5'   | '1.0.6'   | 'allowed'
      'npm'    | 'lodash'          | 'lodash'          | '>=4.0.0 <4.17.21'   | '4.17.x'  | 'blocked'
    end

    with_them do
      it 'returns the outcome for the range', :aggregate_failures do
        post api(path, personal_access_token: pat), params: { ecosystem: ecosystem, name: name, version: version }

        expect(response).to have_gitlab_http_status(:ok)
        expect(json_response['outcome']).to eq(outcome)
      end
    end
  end

  context 'when no policy is linked to the project' do
    it 'returns the allowed outcome with no reason', :aggregate_failures do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('allowed')
      expect(json_response['reason']).to be_nil
    end
  end

  context 'when the same package is evaluated by two projects' do
    let_it_be_with_reload(:other_project) { create(:project, :private, group: group) }
    let_it_be(:other_user) { create(:user, reporter_of: other_project) }

    let(:other_path) { "/projects/#{other_project.id}/dependency_firewall/evaluate" }
    let(:license_rules) { [{ type: 'license', denied: [{ name: 'MIT' }] }] }

    before do
      stub_licensed_features(dependency_firewall: true, audit_events: true)
      create_firewall_policy(rules: license_rules)
      create_firewall_policy(rules: license_rules, project: other_project)
    end

    it 'looks a package up once and audits each project', :aggregate_failures do
      stub_licences_for([{ name: 'MIT' }])
      expect(Security::DependencyFirewall::FetchPackageMaliciousService).to receive(:new).once.and_call_original

      pipeline = create(:ci_pipeline, project: other_project)
      job = create(:ci_build, :running, pipeline: pipeline, project: other_project, user: other_user)

      expect do
        post api(path, personal_access_token: pat), params: params
      end.to change { AuditEvents::ProjectAuditEvent.where(project_id: project.id).count }.by(1)
      expect(json_response['outcome']).to eq('blocked')

      expect do
        post api(other_path, job_token: job.token), params: params
      end.to change { AuditEvents::ProjectAuditEvent.where(project_id: other_project.id).count }.by(1)
      expect(json_response['outcome']).to eq('blocked')
    end

    it 'shares the entry between Maven name forms', :aggregate_failures do
      licences_service = Security::DependencyFirewall::FetchPackageLicensesService
      expect(licences_service).to receive(:new).once.and_wrap_original do |original, **args|
        original.call(**args).tap { |service| allow(service).to receive(:execute).and_return([{ name: 'MIT' }]) }
      end

      %w[org.example:lib org.example/lib].each do |name|
        post api(path, personal_access_token: pat),
          params: { ecosystem: 'maven', name: name, version: '1.0.0' }

        expect(json_response['outcome']).to eq('blocked')
      end
    end
  end

  context 'when the same package is evaluated again', :clean_gitlab_redis_cache do
    let_it_be(:other_user) { create(:user, reporter_of: project) }

    let(:evaluations) { [] }

    before do
      stub_licensed_features(dependency_firewall: true, audit_events: true)
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      stub_licences_for([{ name: 'MIT' }])
      allow_next_instances_of(Security::DependencyFirewall::PolicyEvaluator, nil) do |evaluator|
        allow(evaluator).to receive(:evaluate).and_wrap_original do |original, *args, **kwargs|
          evaluations << evaluator
          original.call(*args, **kwargs)
        end
      end
    end

    it 'reuses the verdict across pipelines, users and tokens of the project', :aggregate_failures do
      jobs = [user, other_user].map do |job_user|
        create(:ci_build, :running, pipeline: create(:ci_pipeline, project: project), project: project,
          user: job_user)
      end

      outcomes = []
      audit_events = AuditEvents::ProjectAuditEvent.where(project_id: project.id)

      expect do
        jobs.each do |job|
          post api(path, job_token: job.token), params: params
          outcomes << json_response.slice('outcome', 'reason')
        end
        post api(path, personal_access_token: pat), params: params
        outcomes << json_response.slice('outcome', 'reason')
      end.to change { audit_events.count }.by(3)

      expect(outcomes.first['outcome']).to eq('blocked')
      expect(outcomes.uniq.size).to eq(1)
      expect(evaluations.size).to eq(1)
      expect(audit_events.order(:id).map { |event| event.details.with_indifferent_access[:custom_message] })
        .to match_array([satisfy { |message| !message.end_with?('(from cache)') }, end_with(' (from cache)'),
          end_with(' (from cache)')])
    end
  end

  context 'when the request carries a session id header' do
    let(:session_header) { described_class::SESSION_HEADER }

    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'GPL-3.0' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'reaches the enforcement service with the conforming header value' do
      expect(Security::DependencyFirewall::EnforcementService).to receive(:firewall_check)
        .with(hash_including(session_id: 'run-abc-123')).and_call_original

      post api(path, personal_access_token: pat), params: params, headers: { session_header => 'run-abc-123' }
    end

    it 'reaches the enforcement service with nil when the header is absent' do
      expect(Security::DependencyFirewall::EnforcementService).to receive(:firewall_check)
        .with(hash_including(session_id: nil)).and_call_original

      post api(path, personal_access_token: pat), params: params
    end

    it 'returns the same status and outcome for an over-length header as for no header at all' do
      post api(path, personal_access_token: pat), params: params
      status_without_header = response.status
      outcome_without_header = json_response['outcome']

      post api(path, personal_access_token: pat), params: params,
        headers: { session_header => 'a' * 256 }

      expect(response).to have_gitlab_http_status(status_without_header)
      expect(json_response['outcome']).to eq(outcome_without_header)
    end

    it 'returns a verdict rather than a 500 for an invalid-UTF-8 header' do
      post api(path, personal_access_token: pat), params: params,
        headers: { session_header => "run-\xFF" }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('allowed')
    end

    # The upload event declares session_id in this MR, and this is the proof the declaration lands
    # together with a producer that can reach it: header in, upload operation in, session id on
    # the upload analytics event out.
    it 'records the session id on the analytics event for an upload evaluation' do
      expect do
        post api(path, personal_access_token: pat), params: params.merge(operation: 'upload'),
          headers: { session_header => 'run-abc-123' }
      end.to trigger_internal_events(
        'collect_dependency_firewall_metrics_on_package_upload_to_package_registry'
      ).with(user: user, project: project, namespace: project.namespace,
        category: 'Security::DependencyFirewall::CreateEventService',
        additional_properties: {
          label: 'allowed',
          property: '0',
          value: an_instance_of(Integer),
          purl: 'pkg:npm/lodash@4.17.21',
          session_id: 'run-abc-123',
          pmdb_cache: 'miss'
        })
    end

    # The one unmocked proof of the whole chain: header in, blocked verdict out, session id on
    # the persisted audit event a compliance reviewer would read.
    it 'records the session id on the audit event for a blocked verdict', :aggregate_failures do
      stub_licensed_features(dependency_firewall: true, audit_events: true)
      stub_licences_for([{ name: 'GPL-3.0' }])

      post api(path, personal_access_token: pat), params: params,
        headers: { session_header => 'run-abc-123' }

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('blocked')
      expect(AuditEvents::ProjectAuditEvent.last.details[:session_id]).to eq('run-abc-123')
    end
  end

  context 'when a malicious rule blocks the package' do
    before do
      create_firewall_policy(rules: [{ type: 'malicious', denied: [{ is_malicious: true }] }])
      stub_licences_for([])
      allow_next_instance_of(Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
        allow(svc).to receive(:execute).and_return([])
      end
      allow_next_instance_of(Security::DependencyFirewall::FetchPackageMaliciousService) do |svc|
        allow(svc).to receive(:execute)
          .and_return([{ advisory: build(:pm_malware_advisory, advisory_xid: 'MAL-0001') }])
      end
    end

    it 'labels the analytics event with the malicious rule rather than license', :aggregate_failures do
      expect do
        post api(path, personal_access_token: pat), params: params
      end.to trigger_internal_events(
        'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
      ).with(user: user, project: project, namespace: project.namespace,
        category: 'Security::DependencyFirewall::CreateEventService',
        additional_properties: {
          label: 'blocked-malicious',
          property: '0',
          value: an_instance_of(Integer),
          purl: 'pkg:npm/lodash@4.17.21',
          pmdb_cache: 'miss'
        })

      expect(json_response['outcome']).to eq('blocked')
    end
  end

  context 'when a package-metadata lookup fails mid-evaluation' do
    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
        allow(svc).to receive(:execute).and_raise(ActiveRecord::QueryCanceled, 'statement timeout')
      end
    end

    it 'returns 503 with the evaluation-failed code' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:service_unavailable)
      expect(json_response['code']).to eq('dependency_firewall_evaluation_failed')
    end
  end

  describe 'POST /projects/:id/dependency_firewall/evaluate_cache' do
    let(:path) { "/projects/#{project.id}/dependency_firewall/evaluate_cache" }
    let(:params) { { packages: [{ ecosystem: 'npm', name: 'lodash', version: '4.17.21' }] } }

    before do
      create_firewall_policy(rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
      stub_licences_for([{ name: 'MIT' }])
    end

    it 'returns the blocked verdict with its findings' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
      expect(json_response['outcome']).to eq('blocked')
      expect(json_response['evaluated']).to eq(1)
      expect(json_response['findings'].first).to include('name' => 'lodash', 'outcome' => 'blocked')
    end

    it 'exposes only the documented fields' do
      post api(path, personal_access_token: pat), params: params

      expect(json_response.keys).to contain_exactly('outcome', 'evaluated', 'findings')
      expect(json_response['findings'].first.keys)
        .to contain_exactly('ecosystem', 'name', 'version', 'outcome', 'reason')
    end

    it 'charges each package against the evaluation rate limit', :clean_gitlab_redis_rate_limiting do
      packages = Array.new(3_001) { |i| { ecosystem: 'npm', name: "pkg-#{i}", version: '1.0.0' } }

      post api(path, personal_access_token: pat), params: { packages: packages }, as: :json

      expect(response).to have_gitlab_http_status(:too_many_requests)
    end

    it 'accepts a CI job token' do
      pipeline = create(:ci_pipeline, project: project)
      job = create(:ci_build, :running, pipeline: pipeline, project: project, user: user)

      post api(path, job_token: job.token), params: params

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'refuses a job token from another project' do
      other_project = create(:project, :private)
      pipeline = create(:ci_pipeline, project: other_project)
      job = create(:ci_build, :running, pipeline: pipeline, project: other_project, user: user)

      post api(path, job_token: job.token), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'refuses an allowlisted job token from another project' do
      public_project = create(:project, :public)
      other_project = create(:project, :private)
      create(:ci_job_token_project_scope_link,
        source_project: public_project, target_project: other_project, direction: :inbound,
        job_token_policies: [:read_packages], default_permissions: false)
      pipeline = create(:ci_pipeline, project: other_project)
      job = create(:ci_build, :running, pipeline: pipeline, project: other_project,
        user: create(:user))

      post api("/projects/#{public_project.id}/dependency_firewall/evaluate_cache", job_token: job.token),
        params: params

      expect(response).to have_gitlab_http_status(:forbidden)
      expect(json_response['message']).to include('can only evaluate packages for its own project')
    end

    it 'returns not found when the feature flag is disabled' do
      stub_feature_flags(dependency_firewall_cache_evaluation: false)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'is enabled for the root group' do
      stub_feature_flags(dependency_firewall_cache_evaluation: project.root_ancestor)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'defines the feature flag as off by default' do
      definition = Feature::Definition.get(:dependency_firewall_cache_evaluation)

      expect(definition.default_enabled).to be(false)
    end

    it 'returns not found when dependency_firewall_access is disabled' do
      stub_feature_flags(dependency_firewall_access: false)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses a guest' do
      guest_pat = create(:personal_access_token, user: create(:user, guest_of: project), scopes: %w[api])

      post api(path, personal_access_token: guest_pat), params: params

      expect(response).to have_gitlab_http_status(:forbidden)
    end

    it 'rejects an unsupported ecosystem' do
      post api(path, personal_access_token: pat),
        params: { packages: [{ ecosystem: 'not-real', name: 'lodash', version: '1.0.0' }] }

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'rejects an empty package list' do
      post api(path, personal_access_token: pat), params: { packages: [] }, as: :json

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'rejects package entries that are not objects' do
      post api(path, personal_access_token: pat), params: { packages: ['lodash'] }, as: :json

      expect(response).to have_gitlab_http_status(:bad_request)
    end

    it 'returns 422 when the firewall is not enforced for the project' do
      group.namespace_settings.update!(dependency_firewall_enabled: false)

      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:unprocessable_entity)
      expect(json_response['code']).to eq('dependency_firewall_not_enforced')
    end

    context 'when a package-metadata lookup fails mid-evaluation' do
      before do
        allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
          allow(svc).to receive(:execute).and_raise(ActiveRecord::QueryCanceled, 'statement timeout')
        end
      end

      it 'returns 503 with the evaluation-failed code' do
        post api(path, personal_access_token: pat), params: params

        expect(response).to have_gitlab_http_status(:service_unavailable)
        expect(json_response['code']).to eq('dependency_firewall_evaluation_failed')
      end
    end

    it_behaves_like 'authorizing granular token permissions', :create_dependency_firewall_evaluation do
      let(:boundary_object) { project }
      let(:request) do
        post api(path, personal_access_token: pat), params: params
      end
    end
  end

  context 'when the service returns a reason the endpoint does not map' do
    before do
      allow_next_instance_of(Security::DependencyFirewall::EvaluatePackageService) do |svc|
        allow(svc).to receive(:execute)
          .and_return(ServiceResponse.error(message: 'unmapped', reason: :unmapped_reason))
      end
    end

    it 'returns 500 rather than a 503 the client would fail closed on' do
      post api(path, personal_access_token: pat), params: params

      expect(response).to have_gitlab_http_status(:internal_server_error)
    end
  end
end
