# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanProfiles::Configuration, feature_category: :security_testing_configuration do
  describe 'associations' do
    it { is_expected.to belong_to(:scan_profile).class_name('Security::ScanProfile').required }
    it { is_expected.to belong_to(:namespace).required }
    it { is_expected.to have_many(:scan_profile_triggers).class_name('Security::ScanProfileTrigger') }
  end

  describe 'validations' do
    subject(:record) { build(:security_scan_profile_configuration) }

    it { is_expected.to be_valid }

    it 'rejects a configuration larger than the 64 KiB size limit', :aggregate_failures do
      record.configuration = { data: 'a' * 65.kilobytes }

      expect(record).not_to be_valid
      expect(record.errors[:configuration]).to include(/too large/)
    end

    describe 'configuration schema' do
      context 'when the profile is a triage_and_remediation type' do
        let_it_be(:profile) { create(:security_scan_profile, :triage_and_remediation) }

        describe 'schema selection by trigger type' do
          using RSpec::Parameterized::TableSyntax

          where(:trigger_type, :valid_configuration) do
            :sbom_ingested                   | { auto_remediation: { enabled: true, cooldown: 3 } }
            :sast_false_positive             | { severity_level: 'high', cwe_classes: ['CWE-89'] }
            :sast_vulnerability_resolution   | { false_positive_confidence: 'likely_false_positive' }
            :secret_detection_false_positive | { severity_level: 'high', run_mode: 'manual' }
            :vulnerability_enrichment        | { run_mode: 'auto' }
          end

          with_them do
            subject(:record) do
              build(:security_scan_profile_configuration, scan_profile: profile, trigger_type: trigger_type)
            end

            it 'selects the schema by trigger type', :aggregate_failures do
              record.configuration = valid_configuration
              expect(record).to be_valid

              record.configuration = valid_configuration.merge(unknown_key: true)
              expect(record).not_to be_valid
              expect(record.errors[:configuration]).to be_present
            end
          end
        end

        describe 'CWE class format' do
          using RSpec::Parameterized::TableSyntax

          where(:trigger_type) { %i[sast_false_positive sast_vulnerability_resolution] }

          with_them do
            it 'rejects a CWE class with a line break', :aggregate_failures do
              record = build(:security_scan_profile_configuration, scan_profile: profile,
                trigger_type: trigger_type, configuration: { cwe_classes: ["junk\nCWE-79"] })

              expect(record).not_to be_valid
              expect(record.errors[:configuration]).to be_present
            end
          end
        end

        describe 'isolation from sibling trigger schemas' do
          using RSpec::Parameterized::TableSyntax

          where(:trigger_type, :sibling_only_configuration) do
            :sbom_ingested                   | { run_mode: 'auto' }
            :sast_false_positive             | { false_positive_confidence: 'likely_false_positive' }
            :sast_vulnerability_resolution   | { auto_remediation: { cooldown: 3 } }
            :secret_detection_false_positive | { cwe_classes: ['CWE-89'] }
            :vulnerability_enrichment        | { cwe_classes: ['CWE-89'] }
          end

          with_them do
            it 'rejects a key that only a sibling trigger schema allows', :aggregate_failures do
              record = build(:security_scan_profile_configuration, scan_profile: profile,
                trigger_type: trigger_type, configuration: sibling_only_configuration)

              expect(record).not_to be_valid
              expect(record.errors[:configuration]).to be_present
            end
          end
        end
      end

      context 'when the profile is a post-processing type with a matching schema' do
        subject(:record) do
          build(:security_scan_profile_configuration,
            scan_profile: build(:security_scan_profile, :dependency_scanning_post_processing))
        end

        it 'accepts a configuration valid under the type schema' do
          record.configuration = { auto_remediation: { cooldown: 3 } }

          expect(record).to be_valid
        end

        it 'accepts open_merge_requests_limit up to the maximum of 30' do
          record.configuration = { auto_remediation: { open_merge_requests_limit: 30 } }

          expect(record).to be_valid
        end

        it 'accepts runner_tags up to the maximum of 20' do
          runner_tags = Array.new(19) { |i| "tag-#{i}" }.push('linux amd64')
          record.configuration = { auto_remediation: { runner_tags: runner_tags } }

          expect(record).to be_valid
        end

        it 'accepts batch_updates and max_updates_per_batch' do
          record.configuration = { auto_remediation: { batch_updates: true, max_updates_per_batch: 30 } }

          expect(record).to be_valid
        end

        it 'accepts max_updates_per_batch at its minimum of 1' do
          record.configuration = { auto_remediation: { max_updates_per_batch: 1 } }

          expect(record).to be_valid
        end

        it 'rejects unknown top-level keys', :aggregate_failures do
          record.configuration = { foo: 'bar' }

          expect(record).not_to be_valid
          expect(record.errors[:configuration]).to be_present
        end

        it 'rejects invalid enum values and out-of-range numbers', :aggregate_failures do
          invalid_diffs = [
            { severity_level: 'extreme' },
            { upgrade_policy: 'platinum' },
            { cooldown: 200 },
            { open_merge_requests_limit: 31 },
            { runner_tags: 'docker' },
            { runner_tags: nil },
            { runner_tags: [nil] },
            { runner_tags: [1] },
            { runner_tags: [''] },
            { runner_tags: [' '] },
            { runner_tags: ['docker,linux'] },
            { runner_tags: ['$CI_PROJECT_NAME'] },
            { runner_tags: ['%CI_PROJECT_NAME%'] },
            { runner_tags: ['a' * 256] },
            { runner_tags: %w[docker docker] },
            { runner_tags: Array.new(21) { |i| "tag-#{i}" } },
            { batch_updates: 'yes' },
            { max_updates_per_batch: 0 },
            { max_updates_per_batch: 31 },
            { max_updates_per_batch: '10' }
          ]

          invalid_diffs.each do |diff|
            record.configuration = { auto_remediation: diff }

            expect(record).not_to(be_valid, "expected #{diff} to be rejected by the schema")
            expect(record.errors[:configuration] + record.errors[:base]).to be_present
          end
        end
      end

      context 'when the profile is a secret_detection type with a matching schema' do
        subject(:record) do
          build(:security_scan_profile_configuration,
            scan_profile: build(:security_scan_profile, scan_type: :secret_detection))
        end

        it 'accepts configurations valid under the type schema', :aggregate_failures do
          [
            {},
            { image_suffix: '' },
            { image_suffix: '-fips' },
            { historic_scan: true },
            { excluded_paths: %w[spec tmp] },
            { excluded_paths: ['a' * 1024] },
            { excluded_paths: Array.new(1024) { 'a' } },
            {
              secure_analyzers_prefix: 'registry.example.com',
              image_suffix: '-fips',
              historic_scan: false,
              log_options: 'HEAD~5..HEAD',
              excluded_paths: %w[spec tmp],
              ruleset_git_reference: 'refs/heads/main'
            }
          ].each do |configuration|
            record.configuration = configuration

            expect(record).to be_valid
          end
        end

        it 'rejects configurations that violate the schema', :aggregate_failures do
          [
            { foo: 'bar' },                              # unknown key
            { image_suffix: 'debug' },                   # outside enum
            { historic_scan: 'yes' },                    # not a boolean
            { excluded_paths: 'spec,tmp' },              # not an array
            { excluded_paths: [1, 2] },                  # not an array of strings
            { excluded_paths: ['a' * 1025] },            # item exceeds max length
            { excluded_paths: Array.new(1025) { 'a' } }, # exceeds max items
            { log_options: 'a' * 1025 },                 # exceeds max length
            { secure_analyzers_prefix: 'a' * 1025 },     # exceeds max length
            { ruleset_git_reference: 'a' * 1025 }        # exceeds max length
          ].each do |configuration|
            record.configuration = configuration

            expect(record).not_to be_valid, "expected #{configuration.inspect} to be invalid"
            expect(record.errors[:configuration]).to be_present
          end
        end
      end

      context 'when the profile is a business_logic type with a matching schema' do
        subject(:record) do
          build(:security_scan_profile_configuration,
            scan_profile: build(:security_scan_profile, scan_type: :business_logic))
        end

        it 'accepts configurations valid under the type schema', :aggregate_failures do
          [{}, { post_review_threads: true }, { post_review_threads: false }].each do |configuration|
            record.configuration = configuration

            expect(record).to be_valid
          end
        end

        it 'rejects configurations that violate the schema', :aggregate_failures do
          [
            { foo: 'bar' },                            # unknown key
            { post_review_threads: true, foo: 'bar' }, # unknown key next to a valid one
            { post_review_threads: 'true' }            # not a boolean
          ].each do |configuration|
            record.configuration = configuration

            expect(record).not_to be_valid, "expected #{configuration.inspect} to be invalid"
            expect(record.errors[:configuration]).to be_present
          end
        end
      end

      context 'when the profile is a sast type with a matching schema' do
        subject(:record) do
          build(:security_scan_profile_configuration,
            scan_profile: build(:security_scan_profile, scan_type: :sast))
        end

        it 'accepts configurations valid under the type schema', :aggregate_failures do
          [
            {},
            { image_suffix: '' },
            { image_suffix: '-fips' },
            { gitlab_adv_sast_incr_scan: true },
            { advanced_sast_partial_scan: 'differential' },
            { advanced_sast_partial_scan: 'false' },
            { excluded_analyzers: %w[semgrep-sast] },
            { excluded_paths: %w[spec tmp] },
            { excluded_paths: ['a' * 1024] },
            { excluded_paths: Array.new(1024) { 'a' } },
            {
              secure_analyzers_prefix: 'registry.example.com',
              image_suffix: '-fips',
              analyzer_image_tag: '5',
              excluded_analyzers: %w[semgrep-sast],
              excluded_paths: %w[spec tmp],
              advanced_sast_partial_scan: 'differential',
              gitlab_adv_sast_incr_scan: false
            }
          ].each do |configuration|
            record.configuration = configuration

            expect(record).to be_valid, "expected #{configuration.inspect} to be valid"
          end
        end

        it 'rejects configurations that violate the schema', :aggregate_failures do
          [
            { foo: 'bar' },                                 # unknown key
            { image_suffix: 'debug' },                      # outside enum
            { advanced_sast_partial_scan: 'true' },         # outside enum
            { gitlab_adv_sast_incr_scan: 'yes' },           # not a boolean
            { excluded_paths: 'spec,tmp' },                 # not an array
            { excluded_paths: [1, 2] },                     # not an array of strings
            { excluded_paths: ['a' * 1025] },               # item exceeds max length
            { excluded_paths: Array.new(1025) { 'a' } },    # exceeds max items
            { excluded_analyzers: 'semgrep-sast' },         # not an array
            { excluded_analyzers: [1, 2] },                 # not an array of strings
            { excluded_analyzers: ['a' * 1025] },           # item exceeds max length
            { excluded_analyzers: Array.new(1025) { 'a' } }, # exceeds max items
            { analyzer_image_tag: 'a' * 1025 },             # exceeds max length
            { secure_analyzers_prefix: 'a' * 1025 }         # exceeds max length
          ].each do |configuration|
            record.configuration = configuration

            expect(record).not_to be_valid, "expected #{configuration.inspect} to be invalid"
            expect(record.errors[:configuration]).to be_present
          end
        end
      end

      context 'when the profile is a dependency_scanning type with a matching schema' do
        subject(:record) do
          build(:security_scan_profile_configuration,
            scan_profile: build(:security_scan_profile, scan_type: :dependency_scanning))
        end

        it 'accepts configurations valid under the type schema', :aggregate_failures do
          [
            {},
            { secure_log_level: 'debug' },
            { excluded_paths: %w[spec tmp] },
            { max_depth: -1 },
            { max_depth: 5 },
            { api_timeout: 5 },                              # minimum boundary
            { api_timeout: 300 },                            # maximum boundary
            { api_scan_download_delay: 1 },                  # minimum boundary
            { api_scan_download_delay: 120 },                # maximum boundary
            { disabled_resolution_jobs: %w[maven python] },
            { pip_extra_index_url: %w[https://a.example.com https://b.example.com] },
            { search_ignore_hidden_dirs: false },
            {
              secure_analyzers_prefix: 'registry.example.com',
              secure_log_level: 'warn',
              include_dev_dependencies: false,
              max_depth: 3,
              disabled_resolution_jobs: %w[gradle],
              maven_args: '-DskipTests'
            }
          ].each do |configuration|
            record.configuration = configuration

            expect(record).to be_valid, "expected #{configuration.inspect} to be valid"
          end
        end

        it 'rejects configurations that violate the schema', :aggregate_failures do
          [
            { foo: 'bar' },                                 # unknown key
            { secure_log_level: 'trace' },                  # outside enum
            { include_dev_dependencies: 'yes' },            # not a boolean
            { max_depth: -2 },                              # below minimum
            { max_depth: 'deep' },                          # not an integer
            { excluded_paths: 'spec,tmp' },                 # not an array
            { disabled_resolution_jobs: 'maven' },          # not an array
            { disabled_resolution_jobs: %w[npm] },          # item outside enum
            { api_timeout: 4 },                             # below minimum
            { api_timeout: 301 },                           # above maximum
            { api_scan_download_delay: 0 },                 # below minimum
            { api_scan_download_delay: 121 },               # above maximum
            { secure_analyzers_prefix: 'a' * 1025 }         # exceeds max length
          ].each do |configuration|
            record.configuration = configuration

            expect(record).not_to be_valid, "expected #{configuration.inspect} to be invalid"
            expect(record.errors[:configuration]).to be_present
          end
        end

        describe 'analyzer_image_version' do
          let(:valid_versions) { ['2', '3', '2.1.0', 'v2-fips', 'a' * 128] }
          let(:invalid_versions) do
            ['', 'a' * 129, 2, '$CI_JOB_TOKEN', '2 3', '2:latest', '../x', '-2', '2/x', "2\n3", "2\n"]
          end

          it 'accepts Docker tag grammar and rejects anything else', :aggregate_failures do
            valid_versions.each do |version|
              record.configuration = { analyzer_image_version: version }

              expect(record).to be_valid, "expected #{version.inspect} to be valid"
            end

            invalid_versions.each do |version|
              record.configuration = { analyzer_image_version: version }

              expect(record).not_to be_valid, "expected #{version.inspect} to be invalid"
            end
          end

          it 'explains a version the pattern rejects' do
            record.configuration = { analyzer_image_version: '-1.0' }

            record.validate

            expect(record.errors.full_messages).to eq([
              'Analyzer image version "-1.0" can contain only letters, digits, underscores, periods, and hyphens, ' \
                'and cannot start with a period or hyphen'
            ])
          end
        end
      end

      describe 'runner_tags' do
        using RSpec::Parameterized::TableSyntax

        let(:limit) { described_class::CiTags::LIMIT }

        where(:scan_type) { %i[sast dependency_scanning secret_detection] }

        with_them do
          subject(:record) do
            build(:security_scan_profile_configuration,
              scan_profile: build(:security_scan_profile, scan_type: scan_type))
          end

          it 'accepts tags CI applies as stored, within the limits', :aggregate_failures do
            [
              [], %w[docker], %w[saas-linux-large-amd64 gpu], ['large runner'], ['a'], ['a' * 255],
              Array.new(limit) { |i| "tag-#{i}" }
            ].each do |tags|
              record.configuration = { runner_tags: tags }

              expect(record).to be_valid, "expected #{tags.inspect} to be valid"
            end
          end

          # CI splits tags on commas and expands variables, so the job would get something else.
          it 'rejects tags that would not reach the job as stored', :aggregate_failures do
            [
              'docker', [''], [' '], ['a,b'], %w[docker docker],
              ['$RUNNER_TAG'], ['docker$'], ['%RUNNER_TAG%'], [1], ['a' * 256],
              Array.new(limit + 1) { |i| "tag-#{i}" }
            ].each do |tags|
              record.configuration = { runner_tags: tags }

              expect(record).not_to be_valid, "expected #{tags.inspect} to be invalid"
            end
          end

          it 'shows the runner tag message for an unsafe tag' do
            record.configuration = { runner_tags: %w[docker $RUNNER] }

            record.validate

            expect(record.errors.full_messages).to eq([
              'Runner tag "$RUNNER" cannot be blank, contain a comma, or contain a CI/CD variable reference'
            ])
          end

          it 'truncates a long runner tag in the message' do
            record.configuration = { runner_tags: %w[$RUNNER_TAG_THAT_RUNS_WELL_PAST_THE_FIFTY_CHARACTER_LIMIT] }

            record.validate

            expect(record.errors.full_messages).to eq([
              'Runner tag "$RUNNER_TAG_THAT_RUNS_WELL_PAST_THE_FIFTY_CHARA..." cannot be blank, contain a comma, ' \
                'or contain a CI/CD variable reference'
            ])
          end

          it 'shows only the length message for an over-long runner tag' do
            record.configuration = { runner_tags: ['a' * 300] }

            record.validate

            expect(record.errors.full_messages).to eq(['A runner tag can have at most 255 characters'])
          end

          it 'shows the runner tag message once for a repeated unsafe tag' do
            record.configuration = { runner_tags: %w[$A $A] }

            record.validate

            expect(record.errors.full_messages).to eq([
              'Runner tags must be unique',
              'Runner tag "$A" cannot be blank, contain a comma, or contain a CI/CD variable reference'
            ])
          end
        end

        context 'when the runner tags are nested' do
          subject(:record) do
            build(:security_scan_profile_configuration,
              scan_profile: build(:security_scan_profile, scan_type: :dependency_scanning_post_processing),
              configuration: { auto_remediation: { runner_tags: %w[$RUNNER] } })
          end

          it 'shows the runner tag message for an unsafe tag' do
            record.validate

            expect(record.errors.full_messages).to eq([
              'Runner tag "$RUNNER" cannot be blank, contain a comma, or contain a CI/CD variable reference'
            ])
          end
        end
      end

      context 'when the profile has no matching schema' do
        using RSpec::Parameterized::TableSyntax

        where(:scan_type, :trigger_type, :rejected_configuration) do
          :sast                   | nil                       | { auto_remediation: { cooldown: 3 } }
          :sast                   | :default_branch_pipeline  | { auto_remediation: { cooldown: 3 } }
          :sast                   | :sast_false_positive      | { run_mode: 'auto' }
          :container_scanning     | :sast_false_positive      | { run_mode: 'auto' }
          :triage_and_remediation | :git_push_event           | { run_mode: 'auto' }
        end

        with_them do
          subject(:record) do
            build(:security_scan_profile_configuration,
              scan_profile: build(:security_scan_profile, scan_type: scan_type), trigger_type: trigger_type)
          end

          it 'falls back to the strict empty schema', :aggregate_failures do
            expect(record).to be_valid # default configuration is {}

            record.configuration = rejected_configuration
            expect(record).not_to be_valid
            expect(record.errors[:configuration]).to be_present
          end
        end
      end
    end

    describe 'trigger_type presence' do
      it 'is required on a triage_and_remediation profile', :aggregate_failures do
        record = build(:security_scan_profile_configuration,
          scan_profile: build(:security_scan_profile, :triage_and_remediation))

        expect(record).not_to be_valid
        expect(record.errors.full_messages).to contain_exactly("Trigger type can't be blank")
      end

      context 'on a scan type with a single schema' do
        using RSpec::Parameterized::TableSyntax

        where(:scan_type) do
          %i[sast secret_detection dependency_scanning dependency_scanning_post_processing business_logic]
        end

        with_them do
          it 'is not required' do
            expect(build(:security_scan_profile_configuration,
              scan_profile: build(:security_scan_profile, scan_type: scan_type))).to be_valid
          end
        end
      end

      # trigger_type is not a column - the trigger owns it - so a record read back has to be told again.
      it 'must be re-supplied on a record read back from the database', :aggregate_failures do
        persisted = create(:security_scan_profile_configuration,
          scan_profile: create(:security_scan_profile, :triage_and_remediation),
          trigger_type: :sast_false_positive, configuration: { run_mode: 'auto' })

        reloaded = described_class.find(persisted.id)

        expect(reloaded.trigger_type).to be_nil
        expect(reloaded).not_to be_valid
        expect(reloaded.errors.full_messages).to include("Trigger type can't be blank")
        expect(reloaded.errors[:configuration]).to be_present

        reloaded.trigger_type = :sast_false_positive
        expect(reloaded).to be_valid
      end
    end
  end

  describe '.trigger_scoped?' do
    using RSpec::Parameterized::TableSyntax

    where(:scan_type, :expected) do
      :triage_and_remediation               | true
      'triage_and_remediation'              | true
      :dependency_scanning_post_processing  | false
      :secret_detection                     | false
      :sast                                 | false
      :business_logic                       | false
      :dependency_scanning                  | false
      :container_scanning                   | false
      nil                                   | false
    end

    with_them do
      it { expect(described_class.trigger_scoped?(scan_type)).to be(expected) }
    end
  end

  describe '.defaults_for' do
    using RSpec::Parameterized::TableSyntax

    let(:registered_defaults) do
      Security::ScanProfiles::Configuration::Defaults::DependencyScanningPostProcessing::VALUES
    end

    let(:triage_sbom_ingested_defaults) do
      Security::ScanProfiles::Configuration::Defaults::TriageAndRemediation::STANDARD[:sbom_ingested]
    end

    let(:triage_sast_false_positive_defaults) do
      Security::ScanProfiles::Configuration::Defaults::TriageAndRemediation::STANDARD[:sast_false_positive]
    end

    where(:scan_type, :trigger_type, :expected) do
      :dependency_scanning_post_processing  | nil                  | ref(:registered_defaults)
      'dependency_scanning_post_processing' | nil                  | ref(:registered_defaults)
      :dependency_scanning_post_processing  | :sbom_ingested       | ref(:registered_defaults)
      :triage_and_remediation               | :sbom_ingested       | ref(:triage_sbom_ingested_defaults)
      'triage_and_remediation'              | 'sbom_ingested'      | ref(:triage_sbom_ingested_defaults)
      :triage_and_remediation               | nil                  | {}
      :triage_and_remediation               | :sast_false_positive | ref(:triage_sast_false_positive_defaults)
      :sast                                 | :sbom_ingested       | {}
      :sbom_ingested                        | nil                  | {}
      :business_logic                       | nil                  | { post_review_threads: false }
    end

    with_them do
      it { expect(described_class.defaults_for(scan_type, trigger_type)).to eq(expected) }
    end
  end

  describe '.strip_defaults' do
    let(:defaults) { described_class.defaults_for(:dependency_scanning_post_processing) }

    subject(:stripped) { described_class.strip_defaults(values, defaults) }

    context 'when values equal the defaults' do
      let(:values) { { auto_remediation: { cooldown: 7, upgrade_policy: 'minor', runner_tags: [] } } }

      it 'drops them and prunes the now-empty hash' do
        expect(stripped).to eq({})
      end
    end

    context 'when values differ from the defaults' do
      let(:values) { { auto_remediation: { cooldown: 3, upgrade_policy: 'minor', runner_tags: ['fast'] } } }

      it 'keeps only the differing leaves' do
        expect(stripped).to eq(auto_remediation: { cooldown: 3, runner_tags: ['fast'] })
      end
    end

    context 'when there are no defaults' do
      let(:defaults) { {} }
      let(:values) { { anything: { nested: true } } }

      it 'returns the values unchanged' do
        expect(stripped).to eq(anything: { nested: true })
      end
    end

    context 'with string keys' do
      let(:values) { { 'auto_remediation' => { 'cooldown' => 3, 'upgrade_policy' => 'minor' } } }

      it 'symbolizes and strips' do
        expect(stripped).to eq(auto_remediation: { cooldown: 3 })
      end
    end
  end

  describe '.with_defaults' do
    let(:defaults) do
      Security::ScanProfiles::Configuration::Defaults::TriageAndRemediation::STANDARD[:sast_false_positive]
    end

    it 'deep-merges the values over the defaults of the trigger type', :aggregate_failures do
      expect(described_class.with_defaults({ 'run_mode' => 'manual' }, :triage_and_remediation, :sast_false_positive))
        .to eq(defaults.merge(run_mode: 'manual'))
      expect(described_class.with_defaults(nil, :triage_and_remediation, :sast_false_positive)).to eq(defaults)
    end
  end

  describe '.effective_for' do
    let_it_be(:group) { create(:group) }
    let_it_be(:profile) do
      create(:security_scan_profile, :dependency_scanning_post_processing, namespace: group)
    end

    let(:trigger) { create(:security_scan_profile_trigger, :sbom_ingested, scan_profile: profile) }
    let(:defaults) { described_class.defaults_for(:dependency_scanning_post_processing) }

    context 'when profile is nil' do
      it 'returns an empty hash' do
        expect(described_class.effective_for(nil, trigger)).to eq({})
      end
    end

    context 'when the trigger type has registered defaults' do
      using RSpec::Parameterized::TableSyntax

      where(:stored_diff, :override) do
        nil                                                  | {}
        {}                                                   | {}
        { auto_remediation: { severity_level: 'critical' } } | { auto_remediation: { severity_level: 'critical' } }
        { auto_remediation: { cooldown: 3 } }                | { auto_remediation: { cooldown: 3 } }
      end

      with_them do
        let(:trigger) do
          create(:security_scan_profile_trigger, :sbom_ingested, scan_profile: profile,
            configuration_values: stored_diff)
        end

        it 'deep-merges the stored diff over the registered defaults' do
          expect(described_class.effective_for(profile, trigger)).to eq(defaults.deep_merge(override))
        end
      end
    end

    context 'when the trigger is nil' do
      it 'returns the scan type defaults' do
        expect(described_class.effective_for(profile, nil)).to eq(defaults)
      end
    end

    context 'when Duo overrides are applicable' do
      let(:project) { instance_double(Project, duo_dependency_bump_breaking_changes_available?: true) }

      it 'overrides auto_remediation.upgrade_policy to "major" and preserves other defaults', :aggregate_failures do
        result = described_class.effective_for(profile, trigger, project: project)

        expect(result.dig(:auto_remediation, :upgrade_policy)).to eq('major')
        expect(result.dig(:auto_remediation, :severity_level)).to eq(defaults.dig(:auto_remediation, :severity_level))
        expect(result.dig(:auto_remediation, :cooldown)).to eq(defaults.dig(:auto_remediation, :cooldown))
      end

      context 'when the trigger stores a different upgrade_policy' do
        it 'overrides the stored value to "major"' do
          config = create(:security_scan_profile_configuration, scan_profile: profile,
            configuration: { auto_remediation: { upgrade_policy: 'patch' } })
          trigger.update!(configuration: config)

          result = described_class.effective_for(profile, trigger, project: project)
          expect(result.dig(:auto_remediation, :upgrade_policy)).to eq('major')
        end
      end
    end

    context 'when Duo is disabled for the project' do
      let(:project) { instance_double(Project, duo_dependency_bump_breaking_changes_available?: false) }

      it 'does not force auto_remediation.upgrade_policy to "major"' do
        result = described_class.effective_for(profile, trigger, project: project)
        expect(result.dig(:auto_remediation, :upgrade_policy))
          .to eq(defaults.dig(:auto_remediation, :upgrade_policy))
      end
    end

    context 'when no project is provided' do
      it 'uses the default upgrade_policy' do
        expect(described_class.effective_for(profile, trigger).dig(:auto_remediation, :upgrade_policy))
          .to eq(defaults.dig(:auto_remediation, :upgrade_policy))
      end
    end

    context 'when the profile is a scanner type and a Duo-eligible project is passed' do
      let_it_be(:scanner_profile) { create(:security_scan_profile, :sast, namespace: group) }
      let(:scanner_trigger) do
        create(:security_scan_profile_trigger, scan_profile: scanner_profile, trigger_type: :default_branch_pipeline)
      end

      let(:project) { instance_double(Project, duo_dependency_bump_breaking_changes_available?: true) }

      it 'does not apply Duo overrides unconditionally' do
        result = described_class.effective_for(scanner_profile, scanner_trigger, project: project)
        expect(result.dig(:auto_remediation, :upgrade_policy)).to be_nil
      end
    end
  end

  describe '.resolve_dependency_bump_enabled?' do
    subject { described_class.send(:resolve_dependency_bump_enabled?, project) }

    context 'when project.duo_dependency_bump_breaking_changes_available? returns true' do
      let_it_be(:group) { build_stubbed(:group) }
      let_it_be(:project) { build_stubbed(:project, group: group) }

      before do
        allow(project).to receive(:duo_dependency_bump_breaking_changes_available?).and_return(true)
      end

      it { is_expected.to be true }
    end

    context 'when project.duo_dependency_bump_breaking_changes_available? returns false' do
      let_it_be(:group) { build_stubbed(:group) }
      let_it_be(:project) { build_stubbed(:project, group: group) }

      before do
        allow(project).to receive(:duo_dependency_bump_breaking_changes_available?).and_return(false)
      end

      it { is_expected.to be false }
    end

    context 'when the project is nil' do
      subject { described_class.send(:resolve_dependency_bump_enabled?, nil) }

      it { is_expected.to be false }
    end
  end
end
