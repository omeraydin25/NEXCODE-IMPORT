# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::CiVariablesMigration::VariableScanService, feature_category: :secrets_management do
  include ReactiveCachingHelpers

  let_it_be(:project, reload: true) { create(:project) }
  let_it_be(:secrets_manager) { create(:project_secrets_manager, :active, project: project) }
  let_it_be(:token_variable) do
    create(:ci_variable, project: project, key: 'DEPLOY_TOKEN', value: "glpat-#{SecureRandom.alphanumeric(20)}")
  end

  let_it_be(:masked_variable) { create(:ci_variable, project: project, masked: true, value: 'Summer2024Prod') }
  let_it_be(:harmless_variable) { create(:ci_variable, project: project, key: 'NODE_ENV', value: 'production') }

  subject(:service) { described_class.new(project) }

  describe '#execute' do
    it 'returns nil until a scan finishes' do
      stub_reactive_cache

      expect(service.execute).to be_nil
    end

    it 'returns the result the reactive cache worker stored', :use_clean_rails_memory_store_caching,
      :aggregate_failures do
      expect(service.execute).to be_nil

      ReactiveCaching::LowUrgencyWorker.new.perform(described_class.name, project.id)
      result = described_class.new(project).execute

      expect(result).to be_finished
      expect(result.scanned_at).to be_a(ActiveSupport::TimeWithZone)
      expect(result.matched_ids).to contain_exactly(token_variable.id)
    end

    context 'when the scan has run' do
      before do
        synchronous_reactive_cache(service)
      end

      it 'returns the rules each variable matched', :aggregate_failures do
        result = service.execute

        expect(result).to be_finished
        expect(result.matched_ids).to contain_exactly(token_variable.id)
        expect(result.rule_matches_for(token_variable).map(&:to_h)).to contain_exactly(
          rule_id: 'gitlab_personal_access_token', title: 'GitLab personal access token'
        )
        expect(result.rule_matches_for(masked_variable)).to be_empty
      end

      it 'records the matched values that refer to other variables, unless raw', :aggregate_failures do
        referencing = create(:ci_variable, project: project, key: 'REGISTRY_TOKEN',
          value: "glpat-#{SecureRandom.alphanumeric(20)}$SUFFIX")
        raw = create(:ci_variable, project: project, key: 'RAW_TOKEN', raw: true,
          value: "glpat-#{SecureRandom.alphanumeric(20)}$SUFFIX")
        unmatched = create(:ci_variable, project: project, key: 'BIN_PATH', value: '$HOME/bin')

        result = service.execute

        expect(result.matched_ids).to include(referencing.id, raw.id)
        expect(result.matched_ids).not_to include(unmatched.id)
        expect(result.referencing_ids).to contain_exactly(referencing.id)
      end

      it 'returns a failed result instead of raising', :aggregate_failures do
        allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
          allow(scanner).to receive(:scan).and_raise(ActiveRecord::StatementInvalid)
        end
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(ActiveRecord::StatementInvalid), project_id: project.id)

        result = service.execute

        expect(result).not_to be_finished
        expect(result.matched_ids).to be_empty
      end
    end

    context 'when the reactive cache worker runs the scan', :use_clean_rails_memory_store_caching do
      def run_scan
        ReactiveCaching::LowUrgencyWorker.new.perform(described_class.name, project.id)
      end

      before do
        service.execute
      end

      it 'collects the rule matches of every batch' do
        stub_const('SecretsManagement::CiVariablesMigration::CiVariableScanner::BATCH_SIZE', 1)
        other_token_variable = create(:ci_variable, project: project, key: 'REGISTRY_TOKEN',
          value: "glpat-#{SecureRandom.alphanumeric(20)}")

        run_scan

        expect(described_class.new(project).execute.matched_ids)
          .to contain_exactly(token_variable.id, other_token_variable.id)
      end

      it 'reports a failure only when the cached result was not already failed' do
        allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
          allow(scanner).to receive(:scan).and_raise(ActiveRecord::StatementInvalid)
        end
        expect(Gitlab::ErrorTracking).to receive(:track_exception).once

        2.times { run_scan }
      end

      it 'keeps the rule matches of the last finished scan when a refresh fails', :aggregate_failures do
        run_scan
        finished = described_class.new(project).execute

        allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
          allow(scanner).to receive(:scan).and_raise(ActiveRecord::StatementInvalid)
        end
        travel(10.minutes) { run_scan }

        result = described_class.new(project).execute
        expect(result).not_to be_finished
        expect(result.matched_ids).to contain_exactly(token_variable.id)
        expect(result.scanned_at).to eq(finished.scanned_at)
      end

      it 'reports a failure that follows a finished scan' do
        run_scan

        allow_next_instance_of(SecretsManagement::CiVariablesMigration::CiVariableScanner) do |scanner|
          allow(scanner).to receive(:scan).and_raise(ActiveRecord::StatementInvalid)
        end
        expect(Gitlab::ErrorTracking).to receive(:track_exception).once

        run_scan
      end

      it 'fails the scan and logs it when the scan runs past its time limit', :aggregate_failures do
        stub_const("#{described_class}::SCAN_TIME_LIMIT", 0)
        allow(Gitlab::AppJsonLogger).to receive(:info)

        run_scan

        expect(described_class.new(project).execute).not_to be_finished
        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(hash_including(
            Labkit::Fields::GL_PROJECT_ID => project.id, 'scan_status' => 'failed', 'deadline_hit' => true
          ))
      end
    end
  end

  describe '#calculate_reactive_cache' do
    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(secrets_manager_ci_variables_migration_phase1: false)
      end

      it 'scans nothing and returns no data', :aggregate_failures do
        expect(SecretsManagement::CiVariablesMigration::CiVariableScanner).not_to receive(:new)

        expect(service.calculate_reactive_cache).to be_nil
      end
    end

    context 'when the secrets manager is not active' do
      let(:inactive_project) do
        create(:project).tap { |project| create(:project_secrets_manager, :provisioning, project: project) }
      end

      it 'scans nothing and returns no data', :aggregate_failures do
        expect(SecretsManagement::CiVariablesMigration::CiVariableScanner).not_to receive(:new)

        expect(described_class.new(inactive_project).calculate_reactive_cache).to be_nil
      end
    end

    context 'when the project has no secrets manager' do
      it 'scans nothing and returns no data', :aggregate_failures do
        expect(SecretsManagement::CiVariablesMigration::CiVariableScanner).not_to receive(:new)

        expect(described_class.new(create(:project)).calculate_reactive_cache).to be_nil
      end
    end

    context 'when the scan fails before it starts' do
      it 'returns a failed result and logs it', :aggregate_failures do
        allow(project).to receive(:secrets_manager).and_raise(ActiveRecord::QueryCanceled)
        allow(Gitlab::AppJsonLogger).to receive(:info)
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(an_instance_of(ActiveRecord::QueryCanceled), project_id: project.id)

        expect(service.calculate_reactive_cache).to include('status' => 'failed', 'rules' => {})
        expect(Gitlab::AppJsonLogger).to have_received(:info)
          .with(hash_including('scan_status' => 'failed', 'variables_count' => 0, 'scan_duration_s' => 0.0))
      end
    end
  end

  describe '.from_cache' do
    it 'returns nil when the project no longer exists' do
      expect(described_class.from_cache(non_existing_record_id)).to be_nil
    end
  end
end
