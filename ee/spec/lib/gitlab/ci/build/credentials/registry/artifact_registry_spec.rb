# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ci::Build::Credentials::Registry::ArtifactRegistry, feature_category: :artifact_registry do
  let_it_be(:cloud_connector_key) { create(:cloud_connector_keys) }
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, organization: organization) }
  let_it_be(:runner) { create(:ci_runner, :project, projects: [project]) }

  let(:executor_type) { :docker }
  let(:runner_manager) { create(:ci_runner_manager, runner: runner, executor_type: executor_type) }
  let(:started_at) { Time.current }
  let(:timeout) { 1.hour.to_i }
  let(:build) do
    create(:ci_build, :running, project: project, user: user, started_at: started_at, timeout: timeout)
  end

  let(:counter) { instance_double(Prometheus::Client::Counter, increment: nil) }

  subject(:credential) { described_class.new(build) }

  before_all do
    create(:organization_user, organization: organization, user: user)
    create(:artifact_registry_namespace_mapping, organization: organization)
  end

  around do |example|
    freeze_time { example.run }
  end

  before do
    # CachingKeyLoader memoizes Keys.current at the class level; pin it to ours.
    allow(::CloudConnector::CachingKeyLoader).to receive(:private_jwk).and_return(cloud_connector_key.to_jwk)
    allow(described_class).to receive(:counter).and_return(counter)
    stub_config(artifact_registry: { api_url: 'https://registry.example.com:5050' })
    build.runner_manager = runner_manager
  end

  def decoded_token
    JWT.decode(credential.password, cloud_connector_key.public_key, true, algorithm: 'RS256').first
  end

  it 'has the shape of the other registry credentials', :aggregate_failures do
    expect(credential.type).to eq('registry')
    expect(credential.url).to eq('registry.example.com:5050')
    expect(credential.username).to eq(::Gitlab::Auth::CI_JOB_USER)
  end

  context 'when every condition holds' do
    it 'issues a token for the job user and the project organization', :aggregate_failures do
      expect(credential).to be_valid

      expect(decoded_token).to include(
        'aud' => %w[gitlab-artifact-registry gitlab-iam-data-access],
        'sub' => user.to_global_id.to_s
      )
      expect(decoded_token['gitlab']).to include('origin_id' => organization.uuid, 'local_id' => user.id)
    end

    it 'carries no job claims' do
      expect(decoded_token['gitlab'].keys.grep(/\Ajob/)).to be_empty
      expect(decoded_token.keys.grep(/\Ajob/)).to be_empty
    end

    it 'expires at the job start plus its timeout' do
      expect(decoded_token['exp']).to eq((started_at + timeout.seconds).to_i)
    end

    it 'counts the issued credential' do
      credential.valid?

      expect(counter).to have_received(:increment).with(result: 'issued', reason: '')
    end

    it 'issues the token once' do
      expect(::Authn::TokenExchange::TokenIssuer).to receive(:new).once.and_call_original

      credential.valid?
      credential.password
    end

    context 'when the job timeout is longer than 12 hours' do
      let(:timeout) { 24.hours.to_i }

      it 'clamps the lifetime to 12 hours' do
        expect(decoded_token['exp'] - decoded_token['iat']).to eq(12.hours.to_i)
      end
    end
  end

  shared_examples 'a skipped credential' do |reason|
    it "carries no credential and counts the skip as #{reason}", :aggregate_failures do
      expect(::Authn::TokenExchange::TokenIssuer).not_to receive(:new)

      expect(credential).not_to be_valid
      expect(counter).to have_received(:increment).with(result: 'skipped', reason: reason)
    end
  end

  # The project's own organization activated too, so a broken fallback can't pass as not_activated.
  shared_examples 'a credential for the project organization' do
    context 'when the project organization has activated the Artifact Registry' do
      before do
        create(:artifact_registry_namespace_mapping, organization: project.organization)
        create(:organization_user, organization: project.organization, user: user)
      end

      it 'issues a token for the project organization' do
        expect(decoded_token['gitlab']).to include('origin_id' => project.organization.uuid)
      end
    end
  end

  context 'when the Artifact Registry is not configured' do
    before do
      stub_config(artifact_registry: { api_url: nil })
    end

    it_behaves_like 'a skipped credential', 'not_configured'

    it 'has no url' do
      expect(credential.url).to be_nil
    end
  end

  context 'when the feature flag is disabled' do
    before do
      stub_feature_flags(ci_artifact_registry_pull_credentials: false)
    end

    it_behaves_like 'a skipped credential', 'flag_disabled'
  end

  context 'when the runner manager reports the Kubernetes executor' do
    let(:executor_type) { :kubernetes }

    it_behaves_like 'a skipped credential', 'kubernetes_executor'
  end

  context 'when the runner manager reports no known executor' do
    let(:executor_type) { :unknown }

    it_behaves_like 'a skipped credential', 'unknown_executor'
  end

  context 'when the job has no runner manager' do
    let(:runner_manager) { nil }

    it_behaves_like 'a skipped credential', 'unknown_executor'
  end

  context 'when the project organization has not activated the Artifact Registry' do
    let_it_be(:other_organization) { create(:organization) }
    let_it_be(:project) { create(:project, organization: other_organization) }
    let_it_be(:runner) { create(:ci_runner, :project, projects: [project]) }

    before_all do
      create(:organization_user, organization: other_organization, user: user)
    end

    it_behaves_like 'a skipped credential', 'not_activated'
  end

  context 'when the project is in a group linked by an activated organization' do
    let_it_be(:default_organization) { create(:organization, :default) } # rubocop:disable Gitlab/RSpec/AvoidCreateDefaultOrganization -- linked groups come from the default organization
    let_it_be(:linked_group) { create(:group, organization: default_organization) }
    let_it_be_with_reload(:project) { create(:project, group: create(:group, parent: linked_group)) }
    let_it_be(:runner) { create(:ci_runner, :project, projects: [project]) }

    before_all do
      create(:organization_linked_group, organization: organization, group: linked_group)
    end

    it 'issues a token for the linking organization', :aggregate_failures do
      expect(credential).to be_valid
      expect(decoded_token['gitlab']).to include('origin_id' => organization.uuid, 'local_id' => user.id)
    end

    it 'resolves the linking organization once per credential' do
      expect(::ArtifactRegistry::TopLevelGroups).to receive(:linked_organization_for).once.and_call_original

      credential.valid?
      credential.password
    end

    # The root group, the link, the linking organization and its own top-level groups.
    it 'adds at most four queries over an unlinked credential' do
      unlinked_build = create(:ci_build, :running, project: create(:project, organization: organization), user: user,
        started_at: started_at, timeout: timeout)
      unlinked_build.runner_manager = runner_manager
      unlinked = ActiveRecord::QueryRecorder.new { described_class.new(unlinked_build).valid? }

      linked = ActiveRecord::QueryRecorder.new { described_class.new(build).valid? }

      expect(linked.count).to be <= unlinked.count + 4
    end

    context 'when the linking organization has top-level groups of its own' do
      before_all do
        create(:group, organization: organization)
      end

      it_behaves_like 'a skipped credential', 'not_activated'
      it_behaves_like 'a credential for the project organization'
    end

    # A transfer moves the root group first and its projects later.
    context 'when the linked group has moved into the linking organization ahead of the project' do
      before do
        Group.id_in(linked_group.id).update_all(organization_id: organization.id)
      end

      it 'issues a token for the linking organization', :aggregate_failures do
        expect(credential).to be_valid
        expect(decoded_token['gitlab']).to include('origin_id' => organization.uuid)
      end
    end

    context 'when the artifact_registry_linked_group feature flag is disabled' do
      before do
        stub_feature_flags(artifact_registry_linked_group: false)
      end

      it_behaves_like 'a skipped credential', 'not_activated'
      it_behaves_like 'a credential for the project organization'
    end

    context 'when the artifact_registry_linked_group feature flag is enabled for the linking organization only' do
      before do
        stub_feature_flags(artifact_registry_linked_group: organization)
      end

      it 'issues a token for the linking organization' do
        expect(decoded_token['gitlab']).to include('origin_id' => organization.uuid)
      end
    end

    context 'when the artifact_registry_linked_group feature flag is enabled for another organization only' do
      before do
        stub_feature_flags(artifact_registry_linked_group: create(:organization))
      end

      it_behaves_like 'a skipped credential', 'not_activated'
      it_behaves_like 'a credential for the project organization'
    end

    # Its users would miss the linked group's members, so the job keeps its own organization.
    context 'when the member sync of linked groups is off' do
      before do
        stub_organization_release(org_linked_group: false)
      end

      it_behaves_like 'a skipped credential', 'not_activated'
      it_behaves_like 'a credential for the project organization'
    end
  end

  context 'when the job user is an admin and the admin_mode application setting is off' do
    let_it_be(:admin) { create(:admin) }

    let(:build) do
      create(:ci_build, :running, project: project, user: admin, started_at: started_at, timeout: timeout)
    end

    before_all do
      create(:organization_user, organization: organization, user: admin)
    end

    before do
      stub_application_setting(admin_mode: false)
    end

    it 'leaves the admin_mode claim out' do
      expect(decoded_token['gitlab']).to include('local_id' => admin.id)
      expect(decoded_token['gitlab']).not_to have_key('admin_mode')
    end
  end

  context 'when the job user is not a member of the project organization' do
    let(:build) do
      create(:ci_build, :running, project: project, user: create(:user), started_at: started_at, timeout: timeout)
    end

    it_behaves_like 'a skipped credential', 'not_member'
  end

  context 'when the job has no user' do
    let(:build) do
      create(:ci_build, :running, project: project, user: nil, started_at: started_at, timeout: timeout)
    end

    it_behaves_like 'a skipped credential', 'not_member'
  end

  context 'when the job user enforces composite identity' do
    let(:build) do
      create(:ci_build, :running, project: project, user: create(:user, :ai_service_account),
        started_at: started_at, timeout: timeout)
    end

    it_behaves_like 'a skipped credential', 'composite_identity'
  end

  context 'when the token issuer raises' do
    let(:error) { StandardError.new('no signing key') }

    before do
      allow_next_instance_of(::Authn::TokenExchange::TokenIssuer) do |issuer|
        allow(issuer).to receive(:token).and_raise(error)
      end
    end

    it 'skips the credential and logs the error', :aggregate_failures do
      expect(::Gitlab::ErrorTracking).to receive(:log_exception)
        .with(error, { Labkit::Fields::GL_PROJECT_ID => project.id, job_id: build.id })

      expect(credential).not_to be_valid
      expect(counter).to have_received(:increment).with(result: 'skipped', reason: 'error')
    end

    it 'does not send the error to error tracking, which runs inside the phase timer' do
      expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)

      credential.valid?
    end
  end

  context 'when a database check raises' do
    let(:error) { ActiveRecord::QueryCanceled.new('canceling statement due to statement timeout') }

    before do
      allow(user).to receive(:member_of_organization?).and_raise(error)
    end

    it 'skips the credential and logs the error', :aggregate_failures do
      expect(::Authn::TokenExchange::TokenIssuer).not_to receive(:new)
      expect(::Gitlab::ErrorTracking).to receive(:log_exception)
        .with(error, { Labkit::Fields::GL_PROJECT_ID => project.id, job_id: build.id })

      expect(credential).not_to be_valid
      expect(counter).to have_received(:increment).with(result: 'skipped', reason: 'error')
    end
  end

  context 'when the job request runs out of time while the token is issued' do
    before do
      allow_next_instance_of(::Authn::TokenExchange::TokenIssuer) do |issuer|
        allow(issuer).to receive(:token).and_raise(::Ci::RegisterJobService::PresentBuildTimeoutError)
      end
    end

    it 're-raises the phase timeout without counting it' do
      expect(::Gitlab::ErrorTracking).not_to receive(:log_exception)

      expect { credential.valid? }.to raise_error(::Ci::RegisterJobService::PresentBuildTimeoutError)
      expect(counter).not_to have_received(:increment)
    end
  end
end
