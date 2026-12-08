# frozen_string_literal: true

require "spec_helper"

RSpec.describe SCA::LicenseCompliance, feature_category: :software_composition_analysis, factory_default: :keep do
  let(:license_compliance) { described_class.new(project, pipeline, target_branch) }
  let_it_be(:mit_spdx_identifier) { 'MIT' }
  let_it_be(:mit_name) { 'MIT License' }
  let_it_be(:project) { create_default(:project, :repository, :private) }
  let_it_be(:security_orchestration_policy_configuration) { create_default(:security_orchestration_policy_configuration, project: project) }
  let_it_be(:security_policy) { create_default(:security_policy, security_orchestration_policy_configuration: security_orchestration_policy_configuration) }
  let_it_be(:merge_request) { create(:merge_request) }
  let(:target_branch) { merge_request.target_branch }
  let_it_be(:bsd_3_spdx_identifier) { 'BSD-3-Clause' }
  let_it_be(:bsd_3_name) { 'BSD 3-Clause "New" or "Revised" License' }

  before_all do
    create(:pm_package, name: "activesupport", purl_type: "gem",
      other_licenses: [{ license_names: ["MIT"], versions: ["5.1.4"] }])
    create(:pm_package, name: "github.com/sirupsen/logrus", purl_type: "golang",
      other_licenses: [{ license_names: ["MIT", "BSD-3-Clause"], versions: ["v1.4.2"] }])
    create(:pm_package, name: "org.apache.logging.log4j/log4j-api", purl_type: "maven",
      other_licenses: [{ license_names: ["BSD-3-Clause"], versions: ["2.6.1"] }])
  end

  before do
    stub_licensed_features(license_scanning: true)
  end

  describe "user scoping" do
    let(:pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

    it "defaults the scoping user to the unscoped sentinel" do
      expect(::Gitlab::LicenseScanning).to receive(:scanner_for_pipeline)
        .with(project, pipeline, ::Gitlab::LicenseScanning::UNSCOPED, self_and_project_descendants: false).and_call_original

      described_class.new(project, pipeline, target_branch)
    end

    it "threads the given user through to the scanner" do
      user = create(:user)

      expect(::Gitlab::LicenseScanning).to receive(:scanner_for_pipeline)
        .with(project, pipeline, user, self_and_project_descendants: false).and_call_original

      described_class.new(project, pipeline, target_branch, user)
    end
  end

  describe "#policies" do
    context 'when license policies are configured with scan result policies' do
      subject(:policies) { license_compliance.policies }

      let(:pipeline) { create(:ci_pipeline, :success, project: project, builds: []) }

      let(:license_check_and_scan_result_policies) do
        [
          { id: 'MIT', name: 'MIT', classification: 'allowed', approval_policy: false },
          { id: 'AML', name: 'Apple MIT License', classification: 'denied', approval_policy: false },
          { id: 'MS-PL', name: 'Microsoft Public License', classification: 'denied', approval_policy: true },
          { id: 'Apache-2.0', name: 'Apache-2.0 License', classification: 'allowed', approval_policy: true }
        ]
      end

      let(:denied_scan_result_policies) do
        [
          { id: 'MIT', name: 'MIT', classification: 'allowed', approval_policy: false },
          { id: 'AML', name: 'Apple MIT License', classification: 'denied', approval_policy: false },
          { id: 'MS-PL', name: 'Microsoft Public License', classification: 'denied', approval_policy: true }
        ]
      end

      let(:only_license_check_policies) do
        [
          { id: 'MIT', name: 'MIT', classification: 'allowed', approval_policy: false },
          { id: 'AML', name: 'Apple MIT License', classification: 'denied', approval_policy: false }
        ]
      end

      let(:only_scan_result_policies) do
        [
          { id: 'Apache-2.0', name: 'Apache-2.0 License', classification: 'allowed', approval_policy: true },
          { id: 'MS-PL', name: 'Microsoft Public License', classification: 'denied', approval_policy: true }
        ]
      end

      using RSpec::Parameterized::TableSyntax

      where(:input, :result) do
        ref(:license_check_and_scan_result_policies) | %w[denied allowed denied allowed denied denied]
        ref(:denied_scan_result_policies) | %w[denied unclassified unclassified allowed denied unclassified]
        ref(:only_license_check_policies) | %w[denied unclassified unclassified allowed unclassified unclassified]
        ref(:only_scan_result_policies) | %w[denied allowed denied denied denied denied]
      end

      with_them do
        let(:report) { create(:ci_reports_license_scanning_report) }

        before do
          report.add_license(id: 'MIT', name: 'MIT License')
          report.add_license(id: 'AML', name: 'Apple MIT License')
          report.add_license(id: 'MS-PL', name: 'Microsoft Public License')
          report.add_license(id: 'Apache-2.0', name: 'Apache-2.0 License')
          report.add_license(id: 'GPL-3-Clause', name: 'GPL-3-Clause')
          report.add_license(id: 'unknown', name: 'unknown')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)

          input.each do |policy|
            scan_result_policy_read = policy[:approval_policy] ? create(:scan_result_policy_read, match_on_inclusion_license: policy[:classification] == 'denied') : nil
            create(:software_license_policy, policy[:classification],
              project: project,
              software_license_spdx_identifier: policy[:id],
              scan_result_policy_read: scan_result_policy_read
            )
          end
        end

        it 'sets classification based on policies' do
          expect(policies.map(&:classification)).to eq(result)
        end
      end
    end

    context 'when a licenses rule omits match_on_inclusion_license' do
      using RSpec::Parameterized::TableSyntax

      subject(:classifications) { license_compliance.policies.to_h { |policy| [policy.name, policy.classification] } }

      let(:pipeline) { create(:ci_pipeline, :success, project: project, builds: []) }
      let(:report) { create(:ci_reports_license_scanning_report) }
      let(:denied_licenses_rule) { create(:approval_policy_rule, :license_finding_with_denied_licenses) }
      let(:allowed_licenses_rule) { create(:approval_policy_rule, :license_finding_with_allowed_licenses) }

      before do
        report.add_license(id: 'MIT', name: 'MIT License')
        report.add_license(id: 'Apache-2.0', name: 'Apache License 2.0')
        report.add_license(id: 'unknown', name: 'unknown')

        allow(license_compliance).to receive(:license_scanning_report).and_return(report)
      end

      def create_license_policy(classification, spdx_identifier, rule, match_on_inclusion_license:)
        scan_result_policy_read = create(:scan_result_policy_read, project: project, approval_policy_rule: rule,
          match_on_inclusion_license: match_on_inclusion_license)

        create(:software_license_policy, classification,
          project: project,
          software_license_spdx_identifier: spdx_identifier,
          approval_policy_rule: rule,
          scan_result_policy_read: scan_result_policy_read
        )
      end

      context 'with a denied list' do
        where(:match_on_inclusion_license) { [false, true] }

        with_them do
          let!(:mit_policy) do
            create_license_policy(:denied, 'MIT', denied_licenses_rule,
              match_on_inclusion_license: match_on_inclusion_license)
          end

          it 'denies only the listed license, regardless of the stored match_on_inclusion_license' do
            expect(classifications).to eq(
              'MIT License' => 'denied',
              'Apache License 2.0' => 'unclassified',
              'unknown' => 'unclassified'
            )
          end

          context 'with compound SPDX expressions' do
            before do
              [
                'MIT AND Apache-2.0',
                'MIT OR Apache-2.0',
                'MIT OR WTFPL',
                'Apache-2.0 AND BSD-3-Clause',
                'GPL-2.0-only WITH Classpath-exception-2.0',
                'Apache-2.0 WITH LLVM-exception'
              ].each { |expression| report.add_license(id: expression, name: expression) }

              %w[WTFPL GPL-2.0-only].each do |spdx_identifier|
                create(:software_license_policy, :denied,
                  project: project,
                  software_license_spdx_identifier: spdx_identifier,
                  approval_policy_rule: denied_licenses_rule,
                  scan_result_policy_read: mit_policy.scan_result_policy_read
                )
              end
            end

            it 'applies SPDX deny-list semantics: AND if any operand is denied, OR only if all are' do
              expect(classifications).to include(
                'MIT AND Apache-2.0' => 'denied',
                'MIT OR Apache-2.0' => 'unclassified',
                'MIT OR WTFPL' => 'denied',
                'Apache-2.0 AND BSD-3-Clause' => 'unclassified',
                'GPL-2.0-only WITH Classpath-exception-2.0' => 'denied',
                'Apache-2.0 WITH LLVM-exception' => 'unclassified'
              )
            end

            context 'when the license_expression_checker feature flag is disabled' do
              before do
                stub_feature_flags(license_expression_checker: false)
              end

              it 'does not evaluate compound expressions, as merge request approval does not' do
                expect(classifications).to include(
                  'MIT AND Apache-2.0' => 'unclassified',
                  'MIT OR WTFPL' => 'unclassified',
                  'GPL-2.0-only WITH Classpath-exception-2.0' => 'unclassified'
                )
              end
            end
          end
        end

        context 'when the OR operands are denied by different rules' do
          let(:other_denied_licenses_rule) { create(:approval_policy_rule, :license_finding_with_denied_licenses) }

          before do
            report.add_license(id: 'MIT OR WTFPL', name: 'MIT OR WTFPL')

            create_license_policy(:denied, 'MIT', denied_licenses_rule, match_on_inclusion_license: false)
            create_license_policy(:denied, 'WTFPL', other_denied_licenses_rule, match_on_inclusion_license: false)
          end

          it 'evaluates each rule on its own, as merge request approval does' do
            expect(classifications).to include('MIT OR WTFPL' => 'unclassified')
          end
        end

        context 'when the rule does not apply to the target branch' do
          let(:denied_licenses_rule) do
            create(:approval_policy_rule, :license_finding_with_denied_licenses).tap do |rule|
              rule.update!(content: rule.content.merge('branches' => ['some-other-branch']))
            end
          end

          before do
            report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

            create_license_policy(:denied, 'MIT', denied_licenses_rule, match_on_inclusion_license: false)
          end

          it 'does not deny the expression' do
            expect(classifications).to include('MIT AND Apache-2.0' => 'unclassified')
          end
        end
      end

      context 'with an allowed list' do
        before do
          report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')
          report.add_license(id: 'MIT OR Apache-2.0', name: 'MIT OR Apache-2.0')

          create_license_policy(:allowed, 'MIT', allowed_licenses_rule, match_on_inclusion_license: false)
        end

        it 'denies every unlisted license and evaluates compound expressions' do
          expect(classifications).to eq(
            'MIT License' => 'allowed',
            'Apache License 2.0' => 'denied',
            'unknown' => 'denied',
            'MIT AND Apache-2.0' => 'denied',
            'MIT OR Apache-2.0' => 'allowed'
          )
        end
      end

      context 'with a denied list alongside an allow-list license_types rule' do
        let(:license_types_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['Apache-2.0'],
              license_states: %w[newly_detected detected]
            })
        end

        before do
          create_license_policy(:denied, 'MIT', denied_licenses_rule, match_on_inclusion_license: false)
          create_license_policy(:allowed, 'Apache-2.0', license_types_rule, match_on_inclusion_license: false)
        end

        it 'still denies unlisted licenses because of the allow-list' do
          expect(classifications).to eq(
            'MIT License' => 'denied',
            'Apache License 2.0' => 'allowed',
            'unknown' => 'denied'
          )
        end
      end

      context 'with a denied list alongside a deny-list license_types rule under the unknown fallback' do
        let(:license_types_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: true,
              license_types: ['GPL-2.0-only'],
              license_states: %w[newly_detected detected]
            })
        end

        before do
          [
            'Apache-2.0 OR Beerware',
            'MIT OR Apache-2.0',
            'MIT AND Apache-2.0',
            'Apache-2.0 WITH LLVM-exception',
            'MIT WITH LLVM-exception'
          ].each { |expression| report.add_license(id: expression, name: expression) }

          create_license_policy(:denied, 'MIT', denied_licenses_rule, match_on_inclusion_license: false)
          create_license_policy(:denied, 'GPL-2.0-only', license_types_rule, match_on_inclusion_license: true)
        end

        it 'evaluates the licenses rule with SPDX deny-list semantics' do
          expect(classifications).to include(
            'Apache-2.0 OR Beerware' => 'allowed',
            'MIT OR Apache-2.0' => 'allowed',
            'MIT AND Apache-2.0' => 'denied',
            'Apache-2.0 WITH LLVM-exception' => 'allowed',
            'MIT WITH LLVM-exception' => 'denied'
          )
        end

        context 'when the OR operands are denied by different licenses rules' do
          let(:other_denied_licenses_rule) { create(:approval_policy_rule, :license_finding_with_denied_licenses) }

          before do
            report.add_license(id: 'MIT OR WTFPL', name: 'MIT OR WTFPL')

            create_license_policy(:denied, 'WTFPL', other_denied_licenses_rule, match_on_inclusion_license: false)
          end

          it 'evaluates each rule on its own, as merge request approval does' do
            expect(classifications).to include('MIT OR WTFPL' => 'allowed')
          end
        end

        context 'when an allow-list licenses rule allows a license that a deny-list rule denies' do
          let(:other_denied_licenses_rule) { create(:approval_policy_rule, :license_finding_with_denied_licenses) }

          before do
            report.add_license(id: 'Beerware OR WTFPL', name: 'Beerware OR WTFPL')

            %w[MIT Apache-2.0 Beerware].each do |spdx_identifier|
              create_license_policy(:allowed, spdx_identifier, allowed_licenses_rule, match_on_inclusion_license: false)
            end
            create_license_policy(:denied, 'Beerware', other_denied_licenses_rule, match_on_inclusion_license: false)
          end

          it 'evaluates the deny-list rule on its own, as merge request approval does' do
            expect(classifications).to include('Beerware OR WTFPL' => 'allowed')
          end
        end

        context 'when the denied list rule does not apply to the target branch' do
          let(:denied_licenses_rule) do
            create(:approval_policy_rule, :license_finding_with_denied_licenses).tap do |rule|
              rule.update!(content: rule.content.merge('branches' => ['some-other-branch']))
            end
          end

          it 'still treats the rule as a deny-list and does not deny the expression' do
            expect(classifications).to include('MIT AND Apache-2.0' => 'allowed')
          end
        end

        context 'when the license_expression_checker feature flag is disabled' do
          before do
            stub_feature_flags(license_expression_checker: false)
          end

          it 'does not deny compound expressions, as merge request approval does not' do
            expect(classifications).to include(
              'Apache-2.0 OR Beerware' => 'allowed',
              'MIT AND Apache-2.0' => 'allowed'
            )
          end
        end
      end

      context 'when the denied list is synced from policy content' do
        let(:denied_licenses_rule) do
          create(:approval_policy_rule, :license_finding_with_denied_licenses, security_policy: security_policy)
        end

        before do
          Security::ScanResultPolicies::ApprovalRules::CreateService.new(
            project: project, security_policy: security_policy, approval_policy_rules: [denied_licenses_rule],
            author: create(:user)
          ).execute
        end

        it 'stores match_on_inclusion_license as false' do
          expect(Security::ScanResultPolicyRead.find_by(approval_policy_rule: denied_licenses_rule))
            .to have_attributes(match_on_inclusion_license: false)
        end

        it 'denies only the listed license' do
          expect(classifications).to eq(
            'MIT License' => 'denied',
            'Apache License 2.0' => 'unclassified',
            'unknown' => 'unclassified'
          )
        end
      end
    end

    context "with cyclonedx report" do
      subject(:policies) { license_compliance.policies }

      context "when a pipeline has not been run for this project" do
        let(:pipeline) { nil }

        it { expect(policies.count).to be_zero }

        context "when the project has policies configured" do
          let!(:mit_policy) { create(:software_license_policy, :denied, software_license_spdx_identifier: mit_spdx_identifier, project: project) }

          it "includes an a policy for a classified license that was not detected in the scan report" do
            expect(policies.count).to eq(1)
            expect(policies[0].id).to eq(mit_policy.id)
            expect(policies[0].name).to eq(mit_name)
            expect(policies[0].url).to be_blank
            expect(policies[0].classification).to eq("denied")
            expect(policies[0].spdx_identifier).to eq(mit_spdx_identifier)
          end

          context "when the target branch is not available" do
            let(:target_branch) { nil }

            it "reports the license as allowed" do
              expect(policies.count).to eq(1)
              expect(policies[0].id).to eq(mit_policy.id)
              expect(policies[0].name).to eq(mit_name)
              expect(policies[0].url).to be_blank
              expect(policies[0].classification).to eq("allowed")
              expect(policies[0].spdx_identifier).to eq(mit_spdx_identifier)
            end
          end

          context "when the policy does not applies to the target branch" do
            before do
              mit_policy.approval_policy_rule.update!(
                content: mit_policy.approval_policy_rule.content.merge('branches' => ['main'])
              )
            end

            let(:target_branch) { 'non-main-branch' }

            it "reports the license as allowed" do
              expect(policies.count).to eq(1)
              expect(policies[0].id).to eq(mit_policy.id)
              expect(policies[0].name).to eq(mit_name)
              expect(policies[0].url).to be_blank
              expect(policies[0].classification).to eq("allowed")
              expect(policies[0].spdx_identifier).to eq(mit_spdx_identifier)
            end
          end
        end
      end

      context "when a pipeline has run" do
        let(:pipeline) { create(:ci_pipeline, :success, project: project, builds: builds) }
        let(:builds) { [] }

        context "when a license scan job is not configured" do
          let(:builds) { [create(:ci_build, :success)] }

          it { expect(policies).to be_empty }
        end

        context "when the license scan job has not finished" do
          let(:builds) { [create(:ee_ci_build, :running, job_artifacts: [artifact])] }
          # Creating the artifact manually skips the artifact upload step and simulates
          # a pending artifact upload.
          let(:artifact) { create(:ee_ci_job_artifact, file_type: :cyclonedx, file_format: :gzip) }

          it { expect(policies).to be_empty }
        end

        context "when a pipeline has successfully produced a cyclonedx report" do
          let(:builds) { [create(:ee_ci_build, :cyclonedx)] }

          let!(:mit_policy) { create(:software_license_policy, :denied, software_license_spdx_identifier: mit_spdx_identifier, project: project) }
          let!(:other_license_policy) do
            create(:software_license_policy, :allowed,
              custom_software_license: create(:custom_software_license, name: 'SOFTWARE-LICENSE'),
              software_license_spdx_identifier: nil, project: project)
          end

          it 'includes a policy for each detected license and classified license' do
            expect(policies.count).to eq(4)
          end

          it 'includes a policy for a detected license that is unclassified' do
            expect(policies[0].id).to be_nil
            expect(policies[0].name).to eq('BSD 3-Clause "New" or "Revised" License')
            expect(policies[0].url).to eq('https://spdx.org/licenses/BSD-3-Clause.html')
            expect(policies[0].classification).to eq('unclassified')
            expect(policies[0].spdx_identifier).to eq('BSD-3-Clause')
          end

          it 'includes a policy for a classified license that was also detected in the scan report' do
            expect(policies[1].id).to eq(mit_policy.id)
            expect(policies[1].name).to eq(mit_name)
            expect(policies[1].url).to eq('https://spdx.org/licenses/MIT.html')
            expect(policies[1].classification).to eq('denied')
            expect(policies[1].spdx_identifier).to eq('MIT')
          end

          it 'includes a policy for an unclassified and unknown license that was detected in the scan report' do
            expect(policies[3].id).to be_nil
            expect(policies[3].name).to eq('unknown')
            expect(policies[3].url).to be_blank
            expect(policies[3].classification).to eq('unclassified')
            expect(policies[3].spdx_identifier).to be_nil
          end
        end
      end
    end
  end

  describe "#find_policies" do
    def assert_matches(item, expected = {})
      actual = expected.keys.index_with do |attribute|
        item.public_send(attribute)
      end
      expect(actual).to eql(expected)
    end

    context "with license_scanning report" do
      let!(:pipeline) { create(:ci_pipeline, :success, project: project, builds: [create(:ee_ci_build, :success, :license_scan_v2_1)]) }
      let!(:mit_policy) { create(:software_license_policy, :denied, software_license_spdx_identifier: mit_spdx_identifier, project: project) }
      let!(:other_license_policy) { create(:software_license_policy, :allowed, custom_software_license: create(:custom_software_license, name: 'SOFTWARE-LICENSE'), software_license_spdx_identifier: nil, project: project) }
      let(:results) { license_compliance.find_policies(detected_only: true) }

      it 'does not process the report' do
        expect(results).to be_empty
      end
    end

    context "with cyclonedx report" do
      let!(:pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }
      let!(:mit_policy) { create(:software_license_policy, :denied, software_license_spdx_identifier: mit_spdx_identifier, project: project) }
      let!(:other_license_policy) { create(:software_license_policy, :allowed, software_license_spdx_identifier: bsd_3_spdx_identifier, project: project) }

      before do
        create(:pm_package, name: "nokogiri", purl_type: "gem",
          other_licenses: [{ license_names: ["CUSTOM_DENIED_LICENSE"], versions: ["1.8.0"] }])
      end

      context 'when searching for policies for licenses that were detected in a scan report' do
        let(:results) { license_compliance.find_policies(detected_only: true) }

        it 'only includes licenses that appear in the latest license scan report' do
          expect(results.count).to eq(4)
        end

        it 'includes a policy for an allowed known license that was detected in the scan report' do
          assert_matches(
            results[0],
            id: other_license_policy.id,
            name: bsd_3_name,
            url: 'https://spdx.org/licenses/BSD-3-Clause.html',
            classification: 'allowed',
            spdx_identifier: bsd_3_spdx_identifier
          )
        end

        it 'includes an entry for an unclassified custom license found in the scan report' do
          assert_matches(
            results[1],
            id: nil,
            name: "CUSTOM_DENIED_LICENSE",
            url: "https://spdx.org/licenses/CUSTOM_DENIED_LICENSE.html",
            classification: "unclassified",
            spdx_identifier: "CUSTOM_DENIED_LICENSE"
          )
        end

        it 'includes an entry for a denied license found in the scan report' do
          assert_matches(
            results[2],
            id: mit_policy.id,
            name: mit_name,
            url: 'https://spdx.org/licenses/MIT.html',
            classification: 'denied',
            spdx_identifier: mit_spdx_identifier
          )
        end

        it 'includes an entry for an unclassified unknown license found in the scan report' do
          assert_matches(
            results[3],
            id: nil,
            name: 'unknown',
            url: nil,
            classification: 'unclassified',
            spdx_identifier: nil
          )
        end

        context "with denied license without spdx identifier" do
          let!(:pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }
          let_it_be(:custom_denied_license) { create(:custom_software_license, name: 'CUSTOM_DENIED_LICENSE') }
          let!(:custom_license_policy) do
            create(:software_license_policy, :denied, custom_software_license: custom_denied_license,
              software_license_spdx_identifier: nil, project: project)
          end

          let(:results) { license_compliance.find_policies(detected_only: true) }

          it 'contains denied license' do
            expect(results.count).to eq(4)
          end
        end
      end

      context "when searching for policies with a specific classification" do
        let(:results) { license_compliance.find_policies(classification: ['allowed']) }

        it 'includes an entry for each `allowed` licensed' do
          expect(results.count).to eq(1)
          assert_matches(
            results[0],
            id: other_license_policy.id,
            name: bsd_3_name,
            url: 'https://spdx.org/licenses/BSD-3-Clause.html',
            classification: 'allowed',
            spdx_identifier: bsd_3_spdx_identifier
          )
        end
      end

      context "when searching for policies by multiple classifications" do
        let(:results) { license_compliance.find_policies(classification: %w[allowed denied]) }

        it 'includes an entry for each `allowed` and `denied` licensed' do
          expect(results.count).to eq(2)
          assert_matches(
            results[0],
            id: other_license_policy.id,
            name: bsd_3_name,
            url: 'https://spdx.org/licenses/BSD-3-Clause.html',
            classification: 'allowed',
            spdx_identifier: bsd_3_spdx_identifier
          )
          assert_matches(
            results[1],
            id: mit_policy.id,
            name: mit_name,
            url: 'https://spdx.org/licenses/MIT.html',
            classification: 'denied',
            spdx_identifier: mit_spdx_identifier
          )
        end
      end

      context "when searching for detected policies matching a classification" do
        let(:results) { license_compliance.find_policies(detected_only: true, classification: %w[allowed denied]) }

        it 'includes an entry for each entry that was detected in the report and matches a classification' do
          expect(results.count).to eq(2)
          assert_matches(
            results[0],
            id: other_license_policy.id,
            name: bsd_3_name,
            url: 'https://spdx.org/licenses/BSD-3-Clause.html',
            classification: 'allowed',
            spdx_identifier: bsd_3_spdx_identifier
          )
          assert_matches(
            results[1],
            id: mit_policy.id,
            name: mit_name,
            url: 'https://spdx.org/licenses/MIT.html',
            classification: 'denied',
            spdx_identifier: mit_spdx_identifier
          )
        end
      end

      context 'when sorting policies' do
        let(:sorted_by_name_asc) { ['BSD 3-Clause "New" or "Revised" License', 'CUSTOM_DENIED_LICENSE', 'MIT License', 'unknown'] }

        where(:attribute, :direction, :expected) do
          sorted_by_name_asc = ['BSD 3-Clause "New" or "Revised" License', 'CUSTOM_DENIED_LICENSE', 'MIT License', 'unknown']
          sorted_by_classification_asc = ['BSD 3-Clause "New" or "Revised" License', 'CUSTOM_DENIED_LICENSE', 'unknown', 'MIT License']
          [
            [:classification, :asc, sorted_by_classification_asc],
            [:classification, :desc, sorted_by_classification_asc.reverse],
            [:name, :desc, sorted_by_name_asc.reverse],
            [:invalid, :asc, sorted_by_name_asc],
            [:name, :invalid, sorted_by_name_asc],
            [:name, nil, sorted_by_name_asc],
            [nil, :asc, sorted_by_name_asc],
            [nil, nil, sorted_by_name_asc]
          ]
        end

        with_them do
          let(:results) { license_compliance.find_policies(sort: { by: attribute, direction: direction }) }

          it { expect(results.map(&:name)).to eq(expected) }
        end

        context 'when using the default sort options' do
          it { expect(license_compliance.find_policies.map(&:name)).to eq(sorted_by_name_asc) }
        end

        context 'when `nil` sort options are provided' do
          it { expect(license_compliance.find_policies(sort: nil).map(&:name)).to eq(sorted_by_name_asc) }
        end
      end
    end
  end

  describe "#latest_build_for_default_branch" do
    subject { license_compliance.latest_build_for_default_branch }

    let(:pipeline) { nil }
    let(:regular_build) { create(:ci_build, :success) }
    let(:license_scan_build) { create(:ee_ci_build, :cyclonedx, :success) }

    context "when a pipeline has never been completed for the project" do
      let(:pipeline) { nil }

      it { is_expected.to be_nil }
    end

    context "when a pipeline has completed successfully and produced a license scan report" do
      let!(:pipeline) { create(:ee_ci_pipeline, :success, project: project, builds: [regular_build, license_scan_build]) }

      it { is_expected.to eq(license_scan_build) }
    end

    context "when a pipeline has completed but does not contain a license scan report" do
      let!(:pipeline) { create(:ci_pipeline, :success, project: project, builds: [regular_build]) }

      it { is_expected.to be_nil }
    end
  end

  describe "#diff_with" do
    context 'when license policies are configured with scan result policies' do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:aml_spdx_identifier) { 'AML' }
      let(:mspl_spdx_identifier) { 'MS-PL' }

      let(:pipeline) { create(:ci_pipeline, :success, project: project, builds: []) }
      let(:base_pipeline) { create(:ci_pipeline, :success, project: project) }
      let(:base_compliance) { project.license_compliance(base_pipeline) }

      let(:base_report) { create(:ci_reports_license_scanning_report) }
      let(:report) { create(:ci_reports_license_scanning_report) }

      let(:scan_result_policy_read_with_inclusion) { create(:scan_result_policy_read, match_on_inclusion_license: true) }
      let(:scan_result_policy_read_without_inclusion) { create(:scan_result_policy_read, match_on_inclusion_license: false) }

      context 'when base_report has new denied licenses' do
        before do
          report.add_license(id: 'MIT', name: 'MIT')
          base_report.add_license(id: 'MIT', name: 'MIT')
          base_report.add_license(id: 'AML', name: 'Apple MIT License')
          base_report.add_license(id: 'MS-PL', name: 'Microsoft Public License')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
          create(:software_license_policy, :denied,
            project: project,
            software_license_spdx_identifier: aml_spdx_identifier,
            scan_result_policy_read: scan_result_policy_read_with_inclusion
          )
        end

        it 'returns differences with denied status' do
          added = diff[:added]

          expect(added[0].spdx_identifier).to eq(aml_spdx_identifier)
          expect(added[0].classification).to eq('denied')
          expect(added[1].spdx_identifier).to eq(mspl_spdx_identifier)
          expect(added[1].classification).to eq('denied')
        end

        context 'when base_report has new denied custom licenses' do
          let(:custom_license) { create(:custom_software_license, name: 'Custom License') }

          before do
            base_report.add_license(id: nil, name: 'Custom License')

            create(:software_license_policy, :denied,
              project: project,
              software_license_spdx_identifier: nil,
              custom_software_license: custom_license,
              scan_result_policy_read: create(:scan_result_policy_read, match_on_inclusion_license: true)
            )
          end

          it 'returns differences with denied status' do
            added = diff[:added]
            expect(added[0].spdx_identifier).to eq(aml_spdx_identifier)
            expect(added[0].classification).to eq('denied')
            expect(added[1].name).to eq(custom_license.name)
            expect(added[1].classification).to eq('denied')
            expect(added[2].spdx_identifier).to eq(mspl_spdx_identifier)
            expect(added[2].classification).to eq('denied')
          end
        end

        context 'when the project contains a software license with an unknown spdx id' do
          let!(:software_license_policy_non_spdx_id) do
            create(:software_license_policy, :denied,
              project: project,
              software_license_spdx_identifier: 'non-spdx-identifier',
              scan_result_policy_read: create(:scan_result_policy_read, match_on_inclusion_license: true)
            )
          end

          it 'tracks the missing license' do
            expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
              kind_of(described_class::LicenseNotFoundError), license_spdx_id: software_license_policy_non_spdx_id.software_license_spdx_identifier,
              project_id: software_license_policy_non_spdx_id.project_id
            )

            diff
          end

          it 'returns differences with denied status' do
            added = diff[:added]

            expect(added[0].spdx_identifier).to eq(aml_spdx_identifier)
            expect(added[0].classification).to eq('denied')
            expect(added[1].spdx_identifier).to eq(mspl_spdx_identifier)
            expect(added[1].classification).to eq('denied')
          end
        end
      end

      context 'when when base_report has new dependencies for the same denied license' do
        before do
          report.add_license(id: 'MIT', name: 'MIT').add_dependency(name: 'Old dependency')
          base_report.add_license(id: 'MIT', name: 'MIT').add_dependency(name: 'New dependency')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :denied,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'returns differences with denied status' do
          added = diff[:added]

          expect(added[0].spdx_identifier).to eq('MIT')
          expect(added[0].classification).to eq('denied')
        end
      end

      context 'when base_report has licenses with compound SPDX expressions' do
        before do
          base_report.add_license(id: 'Apache-2.0 OR MPL-2.0', name: 'Apache-2.0 OR MPL-2.0')
          base_report.add_license(id: 'MIT OR WTFPL', name: 'MIT OR WTFPL')
          base_report.add_license(id: 'MIT AND Zlib', name: 'MIT AND Zlib')
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')
          base_report.add_license(id: 'BSD-3-Clause OR EPL-2.0', name: 'BSD-3-Clause OR EPL-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          ['Apache-2.0', mit_spdx_identifier, 'WTFPL'].each do |spdx_identifier|
            create(:software_license_policy, :allowed,
              project: project,
              software_license_spdx_identifier: spdx_identifier,
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
          end
        end

        it 'allows expressions satisfied by the allowed licenses and denies the others' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq(
            'Apache-2.0 OR MPL-2.0' => 'allowed',
            'MIT OR WTFPL' => 'allowed',
            'MIT AND Zlib' => 'denied',
            'MIT AND Apache-2.0' => 'allowed',
            'BSD-3-Clause OR EPL-2.0' => 'denied'
          )
        end

        it 'does not tag any classification with a reason' do
          reasons = diff[:added].map(&:classification_reason)

          expect(reasons).to all(be_nil)
        end
      end

      context 'when base_report has a compound SPDX expression under a license_types policy' do
        let(:license_types_approval_policy_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['unknown'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            custom_software_license: create(:custom_software_license, name: 'unknown'),
            software_license_spdx_identifier: nil,
            approval_policy_rule: license_types_approval_policy_rule,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'falls back the whole expression to unknown instead of evaluating operands' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'allowed')
        end

        it 'tags the classification with the license_types unknown fallback reason' do
          policy = diff[:added].find { |item| item.name == 'MIT AND Apache-2.0' }

          expect(policy.classification_reason).to eq(:license_types_unknown_fallback)
        end

        context 'when the license_types_unknown_expression_fallback flag is disabled' do
          before do
            stub_feature_flags(license_types_unknown_expression_fallback: false)
          end

          it 'evaluates operands individually instead, unchanged from before this fix' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
          end

          it 'does not tag the classification with a reason' do
            policy = diff[:added].find { |item| item.name == 'MIT AND Apache-2.0' }

            expect(policy.classification_reason).to be_nil
          end
        end

        context 'when a licenses policy denies one of the operands' do
          before do
            create(:software_license_policy, :allowed,
              project: project,
              software_license_spdx_identifier: 'MIT',
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
            create(:software_license_policy, :denied,
              project: project,
              software_license_spdx_identifier: 'Apache-2.0',
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
          end

          it 'is still denied, since either policy type can deny it' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
          end
        end

        context 'when the licenses policy is itself backed by an approval_policy_rule' do
          let(:licenses_approval_policy_rule) do
            create(:approval_policy_rule, :license_finding_with_allowed_licenses)
          end

          before do
            create(:software_license_policy, :allowed,
              project: project,
              software_license_spdx_identifier: 'MIT',
              approval_policy_rule: licenses_approval_policy_rule,
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
            create(:software_license_policy, :denied,
              project: project,
              software_license_spdx_identifier: 'Apache-2.0',
              approval_policy_rule: licenses_approval_policy_rule,
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
          end

          it 'still buckets it by the license_types key, not by rule presence, and denies' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
          end
        end

        context 'when the report also has a plus-suffixed license' do
          before do
            base_report.add_license(id: 'CDDL-1.0+', name: 'CDDL-1.0+')

            create(:software_license_policy, :allowed,
              project: project,
              custom_software_license: create(:custom_software_license, name: 'CDDL-1.0+'),
              software_license_spdx_identifier: nil,
              approval_policy_rule: license_types_approval_policy_rule,
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
          end

          it 'still matches the plus-suffixed license literally, unaffected by the license_types split' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq(
              'MIT AND Apache-2.0' => 'allowed',
              'CDDL-1.0+' => 'allowed'
            )
          end
        end

        context 'when the report also has an OR expression and a WITH expression' do
          before do
            base_report.add_license(id: 'MIT OR Apache-2.0', name: 'MIT OR Apache-2.0')
            base_report.add_license(id: 'GPL-2.0-only WITH Classpath-exception-2.0',
              name: 'GPL-2.0-only WITH Classpath-exception-2.0')
          end

          it 'falls back OR and WITH expressions to unknown too, not just AND' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq(
              'MIT AND Apache-2.0' => 'allowed',
              'MIT OR Apache-2.0' => 'allowed',
              'GPL-2.0-only WITH Classpath-exception-2.0' => 'allowed'
            )
          end
        end
      end

      context 'when the license_types policy explicitly denies unknown' do
        let(:license_types_approval_policy_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['unknown'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :denied,
            project: project,
            custom_software_license: create(:custom_software_license, name: 'unknown'),
            software_license_spdx_identifier: nil,
            approval_policy_rule: license_types_approval_policy_rule,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'denies the expression, matching the explicit denial rather than defaulting to allowed' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
        end

        context 'when a licenses policy allows both operands' do
          before do
            create(:software_license_policy, :allowed,
              project: project,
              software_license_spdx_identifier: 'MIT',
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
            create(:software_license_policy, :allowed,
              project: project,
              software_license_spdx_identifier: 'Apache-2.0',
              scan_result_policy_read: scan_result_policy_read_without_inclusion
            )
          end

          it 'is still denied, since the license_types denial vetoes even when licenses fully allows' do
            classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

            expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
          end
        end
      end

      context 'when the license_types policy does not mention unknown at all' do
        let(:license_types_approval_policy_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['mit'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            approval_policy_rule: license_types_approval_policy_rule,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'denies the expression, since unknown has no explicit policy to allow it' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
        end
      end

      context 'when the license_types policy is deny-list oriented and does not mention unknown' do
        let(:license_types_approval_policy_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: true,
              license_types: ['gpl-2.0-only'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :denied,
            project: project,
            software_license_spdx_identifier: 'GPL-2.0-only',
            approval_policy_rule: license_types_approval_policy_rule,
            scan_result_policy_read: scan_result_policy_read_with_inclusion
          )
          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: 'Apache-2.0',
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'allows the expression, since a deny-list policy allows anything it does not list' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'allowed')
        end
      end

      context 'when the only policy in the project is a deny-list license_types policy denying unknown' do
        let(:license_types_approval_policy_rule) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: true,
              license_types: ['unknown'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :denied,
            project: project,
            custom_software_license: create(:custom_software_license, name: 'unknown'),
            software_license_spdx_identifier: nil,
            approval_policy_rule: license_types_approval_policy_rule,
            scan_result_policy_read: scan_result_policy_read_with_inclusion
          )
        end

        it 'denies the expression, even though no allow-list policy exists anywhere in the project' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
        end

        context 'when the report has more than one unmatched compound expression' do
          before do
            base_report.add_license(id: 'BSD-3-Clause OR EPL-2.0', name: 'BSD-3-Clause OR EPL-2.0')
          end

          it 'checks for an allow-list policy only once, not once per reported license' do
            queries = ActiveRecord::QueryRecorder.new { diff }

            exclusion_allowed_queries = queries.log.count do |sql|
              sql.include?('SELECT 1 AS one') && sql.include?('scan_result_polic')
            end

            expect(exclusion_allowed_queries).to eq(1)
          end

          it 'resolves whether the license_types policy allows unknown only once, not once per reported license' do
            expect(license_compliance).to receive(:rule_allows_unknown?).once.and_call_original

            diff
          end
        end
      end

      context 'when no license policies exist in the project at all' do
        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)
        end

        it 'leaves the expression unclassified, since there is nothing to evaluate it against' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'unclassified')
        end
      end

      context 'when two separate license_types policies disagree on unknown' do
        let(:license_types_approval_policy_rule_allowing_unknown) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['unknown'],
              license_states: %w[newly_detected]
            })
        end

        let(:license_types_approval_policy_rule_without_unknown) do
          create(:approval_policy_rule, :license_finding,
            content: {
              type: 'license_finding',
              branches: [],
              match_on_inclusion_license: false,
              license_types: ['mit'],
              license_states: %w[newly_detected]
            })
        end

        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            custom_software_license: create(:custom_software_license, name: 'unknown'),
            software_license_spdx_identifier: nil,
            approval_policy_rule: license_types_approval_policy_rule_allowing_unknown,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            approval_policy_rule: license_types_approval_policy_rule_without_unknown,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'denies the expression, since the rule that omits unknown vetoes it even though the other allows it' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'denied')
        end
      end

      context 'when no license_types policy applies, only a licenses policy allowing both operands' do
        before do
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: 'MIT',
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: 'Apache-2.0',
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'allows the expression, since an empty license_types policy set defaults to allowed' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq('MIT AND Apache-2.0' => 'allowed')
        end
      end

      context 'when a licenses deny-list rule omits match_on_inclusion_license' do
        before do
          base_report.add_license(id: mit_spdx_identifier, name: mit_name)
          base_report.add_license(id: 'Apache-2.0', name: 'Apache License 2.0')
          base_report.add_license(id: 'MIT AND Apache-2.0', name: 'MIT AND Apache-2.0')
          base_report.add_license(id: 'MIT OR Apache-2.0', name: 'MIT OR Apache-2.0')

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :denied,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            approval_policy_rule: create(:approval_policy_rule, :license_finding_with_denied_licenses),
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'denies the listed license and expressions that SPDX deny-list semantics deny' do
          classifications = diff[:added].to_h { |policy| [policy.name, policy.classification] }

          expect(classifications).to eq(
            mit_name => 'denied',
            'Apache License 2.0' => 'unclassified',
            'MIT AND Apache-2.0' => 'denied',
            'MIT OR Apache-2.0' => 'unclassified'
          )
        end
      end

      context 'when base_report does not have denied licenses' do
        before do
          base_report.add_license(id: mit_spdx_identifier, name: mit_name)

          allow(license_compliance).to receive(:license_scanning_report).and_return(report)
          allow(base_compliance).to receive(:license_scanning_report).and_return(base_report)

          create(:software_license_policy, :allowed,
            project: project,
            software_license_spdx_identifier: mit_spdx_identifier,
            scan_result_policy_read: scan_result_policy_read_without_inclusion
          )
        end

        it 'returns differences with allowed status' do
          added = diff[:added]

          expect(added[0].spdx_identifier).to eq(mit_spdx_identifier)
          expect(added[0].classification).to eq('allowed')
        end
      end
    end

    context "when the head pipeline has not run" do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:pipeline) { nil }

      let!(:base_compliance) { project.license_compliance(base_pipeline) }
      let!(:base_pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      it "returns the differences in licenses introduced by the merge request" do
        expect(diff[:added]).to all(be_instance_of(::SCA::LicensePolicy))
        expect(diff[:added].count).to eq(3)
        expect(diff[:removed]).to be_empty
        expect(diff[:unchanged]).to be_empty
      end
    end

    context "when the project is nil" do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:license_compliance) { described_class.new(nil, nil) }
      let(:base_compliance) { project.license_compliance(base_pipeline) }
      let(:base_pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      it "returns the added licenses as unclassified" do
        expect(diff[:added].count).to eq(3)
        expect(diff[:added]).to all(have_attributes(classification: 'unclassified'))
        expect(diff[:removed]).to be_empty
        expect(diff[:unchanged]).to be_empty
      end
    end

    context "when nothing has changed between the head and the base pipeline" do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:pipeline) { head_pipeline }

      let!(:head_compliance) { project.license_compliance(head_pipeline) }
      let!(:head_pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      let!(:base_compliance) { project.license_compliance(base_pipeline) }
      let!(:base_pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      it "returns the differences in licenses introduced by the merge request" do
        expect(diff[:added]).to be_empty
        expect(diff[:removed]).to be_empty
        expect(diff[:unchanged]).to all(be_instance_of(::SCA::LicensePolicy))
        expect(diff[:unchanged].count).to eq(3)
      end
    end

    context "when the base pipeline removed some licenses" do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:pipeline) { head_pipeline }

      let!(:head_compliance) { project.license_compliance(head_pipeline) }
      let!(:head_pipeline) { create(:ee_ci_pipeline, :with_cyclonedx_report, project: project) }

      let!(:base_compliance) { project.license_compliance(base_pipeline) }
      let!(:base_pipeline) { create(:ee_ci_pipeline, :success, project: project, builds: [create(:ee_ci_build, :success)]) }

      it "returns the differences in licenses introduced by the merge request" do
        expect(diff[:added]).to be_empty
        expect(diff[:unchanged]).to be_empty
        expect(diff[:removed]).to all(be_instance_of(::SCA::LicensePolicy))
        expect(diff[:removed].count).to eq(3)
      end
    end

    context "when the base pipeline added some licenses" do
      subject(:diff) { license_compliance.diff_with(base_compliance) }

      let(:pipeline) { head_pipeline }

      let!(:head_compliance) { project.license_compliance(head_pipeline) }
      let!(:head_pipeline) { create(:ee_ci_pipeline, :success, project: project, builds: [create(:ee_ci_build, :success)]) }

      let!(:base_compliance) { project.license_compliance(base_pipeline) }
      let!(:base_pipeline) { create(:ee_ci_pipeline, :success, project: project, builds: [create(:ee_ci_build, :cyclonedx, :success)]) }

      it "returns the differences in licenses introduced by the merge request" do
        expect(diff[:added]).to all(be_instance_of(::SCA::LicensePolicy))
        expect(diff[:added].count).to eq(3)
        expect(diff[:removed]).to be_empty
        expect(diff[:unchanged]).to be_empty
      end

      context "when a software license record does not have an spdx identifier" do
        let(:license_name) { mit_name }
        let!(:policy) { create(:software_license_policy, :allowed, project: project, software_license_spdx_identifier: mit_spdx_identifier) }

        it "falls back to matching detections based on name rather than spdx id" do
          mit = diff[:added].find { |item| item.name == license_name }

          expect(mit).to be_present
          expect(mit.classification).to eql('allowed')
        end
      end
    end
  end
end
