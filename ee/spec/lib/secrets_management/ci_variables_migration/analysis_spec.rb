# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::CiVariablesMigration::Analysis, :gitlab_secrets_manager,
  feature_category: :secrets_management do
  include ReactiveCachingHelpers

  let_it_be_with_reload(:project) { create(:project, group: create(:group)) }
  let_it_be(:owner) { create(:user, owner_of: project) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }

  let(:secrets_manager) { create(:project_secrets_manager, project: project) }
  let(:user) { maintainer }

  subject(:analysis) { described_class.new(project, user) }

  # @note Built at runtime so no token-shaped literal is committed.
  # @return [String]
  def token
    "glpat-#{SecureRandom.alphanumeric(20)}"
  end

  def run_scan
    allow_next_instance_of(SecretsManagement::CiVariablesMigration::VariableScanService) do |service|
      synchronous_reactive_cache(service)
    end
  end

  describe '#allowed?' do
    before do
      provision_project_secrets_manager(secrets_manager, owner)
    end

    it 'allows a Maintainer, who can manage CI/CD variables and create secrets' do
      expect(analysis).to be_allowed
    end

    it 'denies a user whom OpenBao does not let create secrets' do
      allow_next_instance_of(SecretsManagement::UserPermissions::ProjectEffectiveCapabilitiesService) do |service|
        allow(service).to receive(:execute).and_return({ 'create' => false, 'read_metadata' => true })
      end

      expect(analysis).not_to be_allowed
    end

    context 'with a Developer, who cannot manage CI/CD variables' do
      let(:user) { developer }

      it { is_expected.not_to be_allowed }
    end
  end

  describe '#potential_secrets', :skip_openbao_setup do
    let!(:masked) { create(:ci_variable, project: project, key: 'DB_PASSWORD', masked: true, value: 'Summer2024Prod') }
    let!(:hidden) do
      create(:ci_variable, project: project, key: 'API_PASSWORD', masked: true, hidden: true, value: 'Winter2024Prod')
    end

    let!(:masked_review) do
      create(:ci_variable, :protected, project: project, key: 'REVIEW_PASSWORD', masked: true, value: 'Review2024Prod',
        environment_scope: 'review/*')
    end

    let!(:flagged) do
      create(:ci_variable, project: project, key: 'DEPLOY_TOKEN', value: token, environment_scope: 'review/*')
    end

    before do
      create(:project_secrets_manager, :active, project: project)
      create(:ci_variable, project: project, key: 'NODE_ENV', value: 'production')
    end

    it 'lists masked and hidden variables while scanning, whatever their scope or protection',
      :aggregate_failures do
      expect(analysis.scan_status).to eq(:scanning)
      expect(analysis.potential_secrets).to contain_exactly(masked, hidden, masked_review)
      expect(analysis.reasons_for(masked).map(&:kind)).to eq(['masked'])
      expect(analysis.reasons_for(hidden).map(&:kind)).to eq(['hidden'])
    end

    context 'when the scan finished' do
      let!(:masked_flagged) do
        create(:ci_variable, project: project, key: 'MASKED_TOKEN', masked: true, value: token)
      end

      let!(:hidden_flagged) do
        create(:ci_variable, project: project, key: 'HIDDEN_TOKEN', masked: true, hidden: true, value: token)
      end

      before do
        run_scan
      end

      it 'also lists the variables a rule matched, with their reasons', :aggregate_failures do
        expect(analysis.scan_status).to eq(:finished)
        expect(analysis.potential_secrets)
          .to contain_exactly(masked, hidden, masked_review, flagged, masked_flagged, hidden_flagged)
        expect(analysis.reasons_for(flagged).map(&:to_h)).to contain_exactly(
          a_hash_including(kind: 'secret_detection_rule', rule_id: 'gitlab_personal_access_token')
        )
        expect(analysis.reasons_for(masked_flagged).map(&:kind)).to eq(%w[secret_detection_rule masked])
        expect(analysis.reasons_for(hidden_flagged).map(&:kind)).to eq(%w[secret_detection_rule hidden])
        expect(analysis.reasons_for(masked).map(&:kind)).to eq(['masked'])
      end
    end

    context 'when the latest scan failed after one that finished' do
      before do
        result = SecretsManagement::CiVariablesMigration::VariableScanService::Result.new(
          status: SecretsManagement::CiVariablesMigration::VariableScanService::FAILED,
          scanned_at: 1.hour.ago,
          rules: {
            'gitlab_personal_access_token' => {
              'title' => 'GitLab personal access token', 'variable_ids' => [flagged.id]
            }
          }
        )
        allow_next_instance_of(SecretsManagement::CiVariablesMigration::VariableScanService) do |service|
          allow(service).to receive(:execute).and_return(result)
        end
      end

      it 'keeps listing the variables the earlier scan matched', :aggregate_failures do
        expect(analysis.scan_status).to eq(:failed)
        expect(analysis.potential_secrets).to contain_exactly(masked, hidden, masked_review, flagged)
        expect(analysis.reasons_for(flagged).map(&:kind)).to eq(['secret_detection_rule'])
      end
    end

    context 'when the scan failed' do
      before do
        allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
          allow(scanner).to receive(:scan)
            .and_raise(SecretsManagement::CiVariablesMigration::CiVariableScanner::ScanError)
        end

        run_scan
      end

      it 'lists only masked and hidden variables', :aggregate_failures do
        expect(analysis.scan_status).to eq(:failed)
        expect(analysis.potential_secrets).to contain_exactly(masked, hidden, masked_review)
      end
    end
  end

  describe '#candidates' do
    let!(:migrated) { create(:ci_variable, project: project, key: 'MIGRATED', masked: true) }
    let!(:taken) { create(:ci_variable, project: project, key: 'TAKEN', masked: true) }
    let!(:fresh) { create(:ci_variable, project: project, key: 'FRESH', masked: true) }
    let!(:protected_variable) { create(:ci_variable, :protected, project: project, key: 'PROTECTED', masked: true) }

    subject(:candidates) { analysis.candidates }

    before do
      create(:ci_variable, project: project, key: 'NOT_MASKED')
      create(:ci_variable, project: project, key: 'REVIEW', masked: true, environment_scope: 'review/*')
    end

    def create_secret(name, migrated_from_variable_id: nil)
      SecretsManagement::ProjectSecrets::CreateService.new(project, owner).execute(
        name: name, value: 'value', branch: '*', environment: '*',
        migrated_from_variable_id: migrated_from_variable_id
      )
    end

    it 'returns the list error while the secrets manager is not active' do
      secrets_manager

      expect(candidates).to have_attributes(error?: true, reason: :secrets_manager_inactive)
    end

    context 'when the secrets manager is active' do
      before do
        provision_project_secrets_manager(secrets_manager, owner)
        create_secret('RENAMED', migrated_from_variable_id: migrated.id)
        create_secret('TAKEN')
      end

      it 'leaves out variables that a secret has the key of or was created from, with one list call',
        :aggregate_failures do
        expect(SecretsManagement::ProjectSecrets::ListService).to receive(:new).once.and_call_original

        expect(candidates.payload[:variables]).to contain_exactly(fresh)
        expect(candidates.payload[:secret_names]).to contain_exactly('RENAMED', 'TAKEN')
      end

      it 'keeps protected variables when the project has an exact protected branch' do
        create(:protected_branch, project: project, name: 'main')

        expect(candidates.payload[:variables]).to contain_exactly(fresh, protected_variable)
      end

      it 'leaves out protected variables when every protected branch is a wildcard' do
        create(:protected_branch, project: project, name: 'release/*')

        expect(candidates.payload[:variables]).to contain_exactly(fresh)
      end

      it 'leaves out a variable a rule matched when the scan found it refers to other variables' do
        matched = create(:ci_variable, project: project, key: 'DEPLOY_TOKEN')
        referencing = create(:ci_variable, project: project, key: 'REGISTRY_TOKEN')
        result = SecretsManagement::CiVariablesMigration::VariableScanService::Result.new(
          status: SecretsManagement::CiVariablesMigration::VariableScanService::FINISHED,
          scanned_at: Time.current,
          rules: {
            'gitlab_personal_access_token' => {
              'title' => 'GitLab personal access token', 'variable_ids' => [matched.id, referencing.id]
            }
          },
          referencing_ids: [referencing.id]
        )
        allow_next_instance_of(SecretsManagement::CiVariablesMigration::VariableScanService) do |service|
          allow(service).to receive(:execute).and_return(result)
        end

        expect(candidates.payload[:variables]).to contain_exactly(fresh, matched)
      end

      it 'reads no variable values' do
        expect(Ci::Variable).not_to receive(:attr_encrypted_decrypt)

        candidates.payload[:variables].to_a
      end

      context 'when the user can create secrets and read values but not list them' do
        let(:user) { create(:user, reporter_of: project) }

        before do
          update_project_secrets_permission(
            user: owner, project: project, actions: %w[create read_value], principal: { id: user.id, type: 'User' }
          )
        end

        it 'raises instead of treating every variable as a candidate' do
          expect { candidates }.to raise_error(SecretsManagement::SecretsManagerClient::ApiError, /permission denied/)
        end
      end
    end
  end

  describe '#branch_options and #default_branch_option', :skip_openbao_setup do
    def options_for(variable)
      [analysis.branch_options, analysis.default_branch_option(variable)]
    end

    it 'defaults an unprotected variable to all branches' do
      create(:protected_branch, project: project, name: 'stable')

      expect(options_for(build(:ci_variable, project: project))).to eq([['stable'], '*'])
    end

    context 'with a protected variable' do
      let(:variable) { build(:ci_variable, :protected, project: project) }

      before do
        allow(project).to receive(:default_branch).and_return('main')
        create(:protected_branch, project: project, name: 'stable')
        create(:protected_branch, project: project, name: 'release/*')
      end

      it 'offers the exact protected branches, defaulting to the default branch' do
        allow(project).to receive(:default_branch).and_return('stable')
        create(:protected_branch, project: project, name: 'main')

        expect(options_for(variable)).to eq([%w[main stable], 'stable'])
      end

      it 'defaults to the first when the default branch is not protected' do
        expect(options_for(variable)).to eq([['stable'], 'stable'])
      end

      it 'offers the branches the group protects, once each' do
        stub_licensed_features(group_protected_branches: true)
        create(:protected_branch, project: nil, group: project.group, name: 'main')
        create(:protected_branch, project: nil, group: project.group, name: 'production')
        create(:protected_branch, project: project, name: 'main')

        expect(options_for(variable)).to eq([%w[main production stable], 'main'])
      end
    end
  end

  describe '#branch_allowed?', :skip_openbao_setup do
    before do
      create(:protected_branch, project: project, name: 'stable')
      create(:protected_branch, project: project, name: 'release/*')
    end

    it 'allows all branches and the exact protected branches only', :aggregate_failures do
      expect(analysis.branch_allowed?('*')).to be(true)
      expect(analysis.branch_allowed?('stable')).to be(true)
      expect(analysis.branch_allowed?('release/1.0')).to be(false)
      expect(analysis.branch_allowed?('feature')).to be(false)
    end
  end
end
