# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfileTrigger, feature_category: :security_testing_configuration do
  let_it_be(:group) { create(:group) }
  let_it_be(:scan_profile) { create(:security_scan_profile, namespace: group) }

  describe 'associations' do
    it { is_expected.to belong_to(:scan_profile).class_name('Security::ScanProfile').required }
    it { is_expected.to belong_to(:namespace).required }

    it 'belongs to an autosaving, optional configuration' do
      is_expected.to belong_to(:configuration)
        .class_name('Security::ScanProfiles::Configuration').optional.autosave(true)
    end
  end

  describe 'validations' do
    subject { create(:security_scan_profile_trigger, namespace: group, scan_profile: scan_profile) }

    it { is_expected.to validate_presence_of(:trigger_type) }
    it { is_expected.to validate_uniqueness_of(:security_scan_profile_id).scoped_to(:trigger_type) }

    describe '#trigger_type_compatible_with_profile' do
      using RSpec::Parameterized::TableSyntax

      where(:scan_type, :trigger_type, :valid) do
        :sast                                | :default_branch_pipeline         | true
        :sast                                | :merge_request_pipeline          | true
        :sast                                | :git_push_event                  | false
        :sast                                | :sbom_ingested                   | false
        :sast                                | :vulnerability_enrichment        | false
        :secret_detection                    | :default_branch_pipeline         | true
        :secret_detection                    | :merge_request_pipeline          | true
        :secret_detection                    | :git_push_event                  | true
        :secret_detection                    | :sbom_ingested                   | false
        :secret_detection                    | :vulnerability_enrichment        | false
        :container_scanning                  | :default_branch_pipeline         | false
        :container_scanning                  | :merge_request_pipeline          | false
        :container_scanning                  | :git_push_event                  | false
        :container_scanning                  | :sbom_ingested                   | false
        :dependency_scanning                 | :default_branch_pipeline         | true
        :dependency_scanning                 | :merge_request_pipeline          | true
        :dependency_scanning                 | :git_push_event                  | false
        :dependency_scanning                 | :sbom_ingested                   | false
        :dependency_scanning                 | :vulnerability_enrichment        | false
        :dependency_scanning_post_processing | :default_branch_pipeline         | false
        :dependency_scanning_post_processing | :merge_request_pipeline          | false
        :dependency_scanning_post_processing | :git_push_event                  | false
        :dependency_scanning_post_processing | :sbom_ingested                   | true
        :triage_and_remediation              | :default_branch_pipeline         | false
        :triage_and_remediation              | :merge_request_pipeline          | false
        :triage_and_remediation              | :git_push_event                  | false
        :triage_and_remediation              | :sbom_ingested                   | true
        :triage_and_remediation              | :sast_false_positive             | true
        :triage_and_remediation              | :sast_vulnerability_resolution   | true
        :triage_and_remediation              | :secret_detection_false_positive | true
        :triage_and_remediation              | :vulnerability_enrichment        | true
        :business_logic                      | :default_branch_pipeline         | false
        :business_logic                      | :merge_request_pipeline          | true
        :business_logic                      | :git_push_event                  | false
        :business_logic                      | :sbom_ingested                   | false
        :business_logic                      | :vulnerability_enrichment        | false
        :skillguard                          | :default_branch_pipeline         | true
        :skillguard                          | :merge_request_pipeline          | false
        :skillguard                          | :git_push_event                  | false
        :skillguard                          | :sbom_ingested                   | false
        :skillguard                          | :vulnerability_enrichment        | false
      end

      with_them do
        let(:profile) do
          create(:security_scan_profile, namespace: group, scan_type: scan_type, name: "#{scan_type} #{trigger_type}")
        end

        subject(:trigger) do
          build(:security_scan_profile_trigger, namespace: group, scan_profile: profile, trigger_type: trigger_type)
        end

        it 'enforces the allowed-trigger matrix', :aggregate_failures do
          expect(trigger.valid?).to eq(valid)
          expect(trigger.errors[:trigger_type]).to include("is not allowed for #{scan_type} scan profiles") unless valid
        end
      end
    end

    describe '#configuration_allowed_for_trigger_type' do
      let_it_be(:profile) do
        create(:security_scan_profile, namespace: group, scan_type: :secret_detection, name: 'Secrets')
      end

      let(:configuration_values) { { historic_scan: true } }

      let(:configuration) do
        build(:security_scan_profile_configuration, scan_profile: profile, configuration: configuration_values)
      end

      subject(:trigger) do
        build(:security_scan_profile_trigger, namespace: group, scan_profile: profile,
          trigger_type: trigger_type, configuration: configuration)
      end

      context 'with a git push event trigger' do
        let(:trigger_type) { :git_push_event }

        it 'rejects the custom configuration', :aggregate_failures do
          expect(trigger).to be_invalid
          expect(trigger.errors[:base]).to include('Configuration is not allowed for the git_push_event trigger')
        end

        context 'when the configuration is empty' do
          let(:configuration_values) { {} }

          it { is_expected.to be_valid }
        end
      end

      context 'with a merge request pipeline trigger' do
        let(:trigger_type) { :merge_request_pipeline }

        it { is_expected.to be_valid }
      end
    end

    describe 'errors copied from an autosaved configuration' do
      let_it_be(:profile) do
        create(:security_scan_profile, namespace: group, scan_type: :secret_detection, name: 'Nested errors')
      end

      let(:configuration) do
        build(:security_scan_profile_configuration, scan_profile: profile,
          configuration: { secure_analyzers_prefix: 'a' * 1025 })
      end

      subject(:trigger) do
        build(:security_scan_profile_trigger, namespace: group, scan_profile: profile,
          trigger_type: :merge_request_pipeline, configuration: configuration)
      end

      it 'names the configuration attribute once', :aggregate_failures do
        expect(trigger).to be_invalid
        expect(trigger.errors.full_messages)
          .to contain_exactly('Configuration string length at `/secure_analyzers_prefix` is greater than: 1024')
      end
    end
  end

  describe '.with_not_deleted_profile' do
    let_it_be(:deleted_profile) { create(:security_scan_profile, namespace: group, scan_type: :secret_detection) }

    let_it_be(:trigger) do
      create(:security_scan_profile_trigger, namespace: group, scan_profile: scan_profile,
        trigger_type: :merge_request_pipeline)
    end

    let_it_be(:deleted_profile_trigger) do
      create(:security_scan_profile_trigger, namespace: group, scan_profile: deleted_profile,
        trigger_type: :merge_request_pipeline)
    end

    before do
      Security::ScanProfile.find(deleted_profile.id).destroy!
    end

    it 'excludes triggers whose profile is soft-deleted' do
      expect(described_class.with_not_deleted_profile).to contain_exactly(trigger)
    end
  end

  describe '#ci_variables' do
    let_it_be(:secret_detection_profile) do
      create(:security_scan_profile, namespace: group, scan_type: :secret_detection)
    end

    context 'when the trigger has a linked configuration' do
      # Built in memory: the schema permitting these keys is added separately.
      let(:configuration) do
        build(:security_scan_profile_configuration,
          scan_profile: secret_detection_profile, configuration: { log_options: 'a..b' })
      end

      subject(:trigger) do
        build(:security_scan_profile_trigger, namespace: group, scan_profile: secret_detection_profile,
          trigger_type: :merge_request_pipeline, configuration: configuration)
      end

      it 'translates the effective configuration into CI variables' do
        expect(trigger.ci_variables).to eq('SECRET_DETECTION_LOG_OPTIONS' => 'a..b')
      end
    end

    context 'when the trigger has no configuration' do
      subject(:trigger) do
        build(:security_scan_profile_trigger, namespace: group, scan_profile: secret_detection_profile,
          trigger_type: :merge_request_pipeline)
      end

      it 'returns an empty hash' do
        expect(trigger.ci_variables).to eq({})
      end
    end

    context 'when the profile is a dependency_scanning type' do
      let_it_be(:dependency_scanning_profile) do
        create(:security_scan_profile, namespace: group, scan_type: :dependency_scanning)
      end

      let(:configuration) do
        build(:security_scan_profile_configuration, scan_profile: dependency_scanning_profile,
          configuration: { excluded_paths: %w[spec tmp], max_depth: -1, disabled_resolution_jobs: %w[maven] })
      end

      subject(:trigger) do
        build(:security_scan_profile_trigger, namespace: group, scan_profile: dependency_scanning_profile,
          trigger_type: :merge_request_pipeline, configuration: configuration)
      end

      it 'translates the effective configuration into the CI variables injected into the scan job' do
        expect(trigger.ci_variables).to eq(
          'DS_EXCLUDED_PATHS' => 'spec,tmp',
          'DS_MAX_DEPTH' => '-1',
          'DS_DISABLED_RESOLUTION_JOBS' => 'maven'
        )
      end
    end

    context 'when the profile is a triage_and_remediation type' do
      using RSpec::Parameterized::TableSyntax

      let_it_be(:triage_profile) { create(:security_scan_profile, :triage_and_remediation, namespace: group) }

      where(:trigger_type, :configuration_values) do
        :sbom_ingested                   | { auto_remediation: { cooldown: 3, upgrade_policy: 'minor' } }
        :sast_false_positive             | { severity_level: 'high', cwe_classes: ['CWE-89'], run_mode: 'auto' }
        :sast_vulnerability_resolution   | { run_mode: 'auto', false_positive_confidence: 'likely_false_positive' }
        :secret_detection_false_positive | { severity_level: 'high', run_mode: 'manual' }
        :vulnerability_enrichment        | { run_mode: 'auto' }
      end

      with_them do
        subject(:trigger) do
          build(:security_scan_profile_trigger, namespace: group, scan_profile: triage_profile,
            trigger_type: trigger_type, configuration_values: configuration_values)
        end

        it 'creates no CI variables from its settings' do
          expect(trigger.ci_variables).to eq({})
        end
      end
    end
  end

  describe '#ci_inputs' do
    let_it_be(:dependency_scanning_profile) do
      create(:security_scan_profile, namespace: group, name: 'DS inputs', scan_type: :dependency_scanning)
    end

    let_it_be(:sast_profile) { create(:security_scan_profile, namespace: group, name: 'SAST inputs', scan_type: :sast) }

    let(:scan_profile) { dependency_scanning_profile }
    let(:configuration_values) { nil }
    let(:trigger_type) { :merge_request_pipeline }

    let(:trigger) do
      build(:security_scan_profile_trigger, namespace: group, scan_profile: scan_profile,
        trigger_type: trigger_type, configuration_values: configuration_values)
    end

    context 'with a dependency scanning configuration' do
      let(:configuration_values) { { 'max_depth' => 3, 'include_dev_dependencies' => false } }

      it 'translates the effective configuration into v2 inputs' do
        expect(trigger.ci_inputs).to eq(max_scan_depth: 3, include_dev_dependencies: false)
      end
    end

    context 'when the trigger has no configuration' do
      it 'returns an empty hash' do
        expect(trigger.ci_inputs).to eq({})
      end
    end

    context 'with a setting that has no CI/CD variable' do
      let(:configuration_values) { { 'max_depth' => 3, 'analyzer_image_version' => '3' } }

      it 'passes it as an input and not as a CI/CD variable', :aggregate_failures do
        expect(trigger.ci_variables).to eq('DS_MAX_DEPTH' => '3')
        expect(trigger.ci_inputs).to eq(max_scan_depth: 3, analyzer_image_version: '3')
      end
    end

    context 'with a SAST profile' do
      let(:scan_profile) { sast_profile }
      let(:configuration_values) { { excluded_paths: %w[spec] } }

      it 'maps no SAST inputs yet' do
        expect(trigger.ci_inputs).to eq({})
      end
    end

    context 'with a trigger-scoped scan type' do
      let(:scan_profile) do
        create(:security_scan_profile, :dependency_scanning_post_processing, namespace: group,
          name: 'Post processing inputs')
      end

      let(:trigger_type) { :sbom_ingested }

      it 'returns an empty hash' do
        expect(trigger.ci_inputs).to eq({})
      end
    end

    context 'when the guard rejects a value' do
      let(:configuration_values) { { excluded_paths: ['x}'] } }

      it 'drops it from the inputs but keeps it in the CI variables', :aggregate_failures do
        expect(trigger.ci_inputs).to eq({})
        expect(trigger.ci_variables).to eq('DS_EXCLUDED_PATHS' => 'x}')
      end
    end

    context 'with a value for every mapped key' do
      let(:samples) { { string: 'x.example.com', number: 7, boolean: true, comma_separated_strings: %w[a b] } }
      let(:input_mappings) { Security::ScanProfiles::Configuration::CiInputs::MAPPINGS[:dependency_scanning] }
      let(:env_mappings) { Security::ScanProfiles::Configuration::ScanProfileVariables::MAPPINGS[:dependency_scanning] }
      let(:comparable) { input_mappings.except(:analyzer_image_version) }
      let(:configuration_values) { input_mappings.transform_values { |definition| samples.fetch(definition[:type]) } }

      it 'agrees with the CI variables for every emitted input', :aggregate_failures do
        expect(trigger.ci_inputs.size).to eq(input_mappings.size)

        comparable.each do |key, definition|
          expect(env_mappings).to have_key(key)

          env_value = trigger.ci_variables.fetch(env_mappings.fetch(key)[:env])
          expect(env_value).to eq(trigger.ci_inputs.fetch(definition[:input]).to_s)
        end
      end
    end
  end

  describe '#ci_tags' do
    let_it_be(:sast_profile) { create(:security_scan_profile, namespace: group, name: 'SAST tags', scan_type: :sast) }
    let(:configuration_values) { nil }

    let(:trigger) do
      build(:security_scan_profile_trigger, namespace: group, scan_profile: sast_profile,
        trigger_type: :merge_request_pipeline, configuration_values: configuration_values)
    end

    context 'with runner tags configured' do
      let(:configuration_values) { { runner_tags: %w[docker large] } }

      it 'returns the tags without turning them into CI variables or inputs', :aggregate_failures do
        expect(trigger.ci_tags).to eq(%w[docker large])
        expect(trigger.ci_variables).to eq({})
        expect(trigger.ci_inputs).to eq({})
      end
    end

    context 'with a stored tag that skipped validation' do
      let(:configuration_values) { { runner_tags: %w[docker $RUNNER_TAG] } }

      it 'drops the unsafe tag' do
        expect(trigger.ci_tags).to eq(%w[docker])
      end
    end

    context 'when the trigger has no configuration' do
      it 'returns nil' do
        expect(trigger.ci_tags).to be_nil
      end
    end
  end

  context 'with loose foreign key on namespaces.id' do
    it_behaves_like 'cleanup by a loose foreign key' do
      let_it_be(:parent) { group }
      let_it_be(:model) { create(:security_scan_profile_trigger, scan_profile: scan_profile, namespace: parent) }
    end
  end
end
