# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanResultPolicies::UpdateApprovalsService, feature_category: :security_policy_management do # rubocop:disable RSpec/SpecFilePathFormat -- split from update_approvals_service_spec.rb by topic
  include DependencyFilterSbomHelpers

  describe '#execute' do
    include_context 'with update approvals service execute setup'

    context 'with atomic scanner rule criteria' do
      let_it_be(:atomic_policy_rule) do
        create(:approval_policy_rule, :scan_finding, content: {
          'type' => 'scan_finding',
          'branches' => [],
          'scanners' => [
            { 'type' => 'dependency_scanning', 'vulnerability_attributes' => { 'fix_available' => true } }
          ],
          'severity_levels' => %w[high],
          'vulnerability_states' => %w[new_needs_triage new_dismissed],
          'vulnerabilities_allowed' => 0
        })
      end

      let!(:report_approver_rule) do
        create(:report_approver_rule, :scan_finding,
          merge_request: merge_request,
          approvals_required: approvals_required,
          scanners: scanners,
          vulnerabilities_allowed: vulnerabilities_allowed,
          severity_levels: severity_levels,
          vulnerability_states: vulnerability_states,
          scan_result_policy_read: scan_result_policy_read,
          approval_policy_rule: atomic_policy_rule
        )
      end

      it 'uses GroupedFindingsEvaluator for evaluation' do
        expect(Security::ScanResultPolicies::GroupedFindingsEvaluator)
          .to receive(:new).at_least(:once).and_call_original

        execute
      end

      context 'when grouped findings violate the policy' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        before_all do
          Array.new(5) { SecureRandom.uuid }.each do |uuid|
            create(:security_finding, :with_finding_data, scan: pipeline_scan, scanner: scanner,
              severity: 'high', uuid: uuid)
          end
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when the only findings have a placeholder solution' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        before_all do
          create(:security_finding, :with_finding_data, scan: pipeline_scan, scanner: scanner, severity: 'high',
            remediation_byte_offsets: [], solution: 'Unfortunately, there is no solution available yet.')
        end

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when grouped findings do not violate the policy' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 100 }

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'when group result has per-group vulnerabilities_allowed override' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_with_allowed) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true },
                'vulnerabilities_allowed' => 100
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[new_needs_triage new_dismissed],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_with_allowed
          )
        end

        it_behaves_like 'sets approvals_required to 0'
      end

      context 'when group result has mixed vulnerability_states including pre-existing' do
        let(:vulnerability_states) { %w[detected new_needs_triage] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_mixed_states) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true }
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected new_needs_triage],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_mixed_states
          )
        end

        it 'calls VulnerabilitiesCountService for pre-existing states' do
          expect(Security::ScanResultPolicies::VulnerabilitiesCountService).to receive(:new)
            .with(hash_including(states: %w[detected]))
            .and_call_original

          execute
        end
      end

      context 'when no findings exist in the source pipeline' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }
        let(:severity_levels) { %w[critical] }

        it_behaves_like 'sets approvals_required to 0'
        it_behaves_like 'triggers policy bot comment', false
      end

      context 'with multiple scanners having different attributes' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let_it_be(:atomic_policy_rule_multi_scanner) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              { 'type' => 'dependency_scanning', 'vulnerability_attributes' => { 'fix_available' => true } },
              { 'type' => 'sast', 'vulnerability_attributes' => { 'known_exploited' => true } }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[new_needs_triage new_dismissed],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: %w[dependency_scanning sast],
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_multi_scanner
          )
        end

        let(:vulnerabilities_allowed) { 0 }

        before_all do
          Array.new(3) { SecureRandom.uuid }.each do |uuid|
            create(:security_finding, :with_finding_data, scan: pipeline_scan, scanner: scanner,
              severity: 'high', uuid: uuid)
          end
        end

        before_all do
          sast_build = create(:ci_build, :success, name: 'sast_1', pipeline: pipeline, project: project)
          create(:security_scan, :succeeded, project: project, build: sast_build, scan_type: 'sast')
          create(:security_scan, :succeeded, project: project, pipeline: target_pipeline, scan_type: 'sast')
        end

        it_behaves_like 'does not update approvals_required'
        it_behaves_like 'triggers policy bot comment', true
      end

      context 'when only some scanner groups violate the policy' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_partial_violation) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              { 'type' => 'dependency_scanning', 'vulnerabilities_allowed' => 0 },
              { 'type' => 'sast', 'vulnerabilities_allowed' => 10 }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[new_needs_triage new_dismissed],
            'vulnerabilities_allowed' => 0
          })
        end

        let(:violating_uuids) { Array.new(3) { SecureRandom.uuid } }
        let(:non_violating_uuids) { Array.new(2) { SecureRandom.uuid } }

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: %w[dependency_scanning sast],
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_partial_violation
          )
        end

        before do
          violating_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: violating_uuids, vulnerabilities_allowed: 0,
            vulnerability_states: %w[new_needs_triage new_dismissed]
          )
          non_violating_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: non_violating_uuids, vulnerabilities_allowed: 10,
            vulnerability_states: %w[new_needs_triage new_dismissed]
          )

          source_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [violating_group, non_violating_group])
          target_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [])

          allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new)
            .and_return(source_evaluator, target_evaluator)
        end

        it 'only includes uuids from the violating scanner group in violation data' do
          execute

          violation_data = last_violation.violation_data
          newly_detected = violation_data.dig('violations', 'scan_finding', 'uuids', 'newly_detected')

          expect(newly_detected).to match_array(violating_uuids)
          expect(newly_detected).not_to include(*non_violating_uuids)
        end

        it_behaves_like 'does not update approvals_required'
      end

      context 'when mixed state group exceeds allowed count via pre-existing vulnerabilities' do
        let(:vulnerability_states) { %w[detected new_needs_triage] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_exceeded) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true }
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected new_needs_triage],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_exceeded
          )
        end

        before do
          allow_next_instance_of(Security::ScanResultPolicies::VulnerabilitiesCountService) do |svc|
            allow(svc).to receive(:execute).and_return({ count: 5, exceeded_allowed_count: true })
          end
        end

        it_behaves_like 'does not update approvals_required'
      end

      context 'when mixed state group has only pre-existing states' do
        let(:vulnerability_states) { %w[detected] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_preexisting_only) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true }
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_preexisting_only
          )
        end

        before do
          allow_next_instance_of(Security::ScanResultPolicies::VulnerabilitiesCountService) do |svc|
            allow(svc).to receive(:execute).and_return({ count: 3, exceeded_allowed_count: false })
          end
        end

        it 'does not add newly detected count to total' do
          execute

          expect(report_approver_rule.reload.approvals_required).not_to eq(0)
        end
      end

      context 'when pre-existing only states do not include newly detected in total' do
        let(:vulnerability_states) { %w[detected] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:pre_existing_uuids) { Array.new(3) { SecureRandom.uuid } }
        let_it_be(:new_finding_uuid) { SecureRandom.uuid }

        let_it_be(:atomic_policy_rule_preexisting_no_newly_detected) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true }
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_preexisting_no_newly_detected
          )
        end

        before_all do
          (pre_existing_uuids + [new_finding_uuid]).each do |uuid|
            create(:security_finding, :with_finding_data, scan: pipeline_scan, scanner: scanner,
              severity: 'high', uuid: uuid)
          end

          pre_existing_uuids.each do |uuid|
            create(:security_finding, :with_finding_data, scan: target_scan, scanner: scanner,
              severity: 'high', uuid: uuid)
          end
        end

        before do
          allow_next_instance_of(Security::ScanResultPolicies::VulnerabilitiesCountService) do |svc|
            allow(svc).to receive(:execute).and_return({ count: 3, exceeded_allowed_count: false })
          end
        end

        it 'does not include newly detected count in total' do
          execute

          expect(report_approver_rule.reload.approvals_required).not_to eq(0)
        end
      end

      context 'when mixed state group has only pre-existing states and does not exceed allowed' do
        let(:vulnerability_states) { %w[detected new_needs_triage] }
        let(:vulnerabilities_allowed) { 5 }

        let_it_be(:atomic_policy_rule_preexisting_no_exceed) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              { 'type' => 'dependency_scanning', 'vulnerability_attributes' => { 'fix_available' => true } },
              { 'type' => 'sast', 'vulnerability_attributes' => { 'known_exploited' => true } }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected new_needs_triage],
            'vulnerabilities_allowed' => 5
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: %w[dependency_scanning sast],
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_preexisting_no_exceed
          )
        end

        before do
          pre_existing_uuids = Array.new(3) { SecureRandom.uuid }

          source_preexisting_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: pre_existing_uuids, vulnerabilities_allowed: 5, vulnerability_states: %w[detected]
          )
          source_newly_detected_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: [SecureRandom.uuid], vulnerabilities_allowed: 5, vulnerability_states: %w[new_needs_triage]
          )
          target_group_result = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: pre_existing_uuids, vulnerabilities_allowed: nil, vulnerability_states: %w[detected]
          )

          source_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [source_preexisting_group, source_newly_detected_group])
          target_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [target_group_result])

          allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new)
            .and_return(source_evaluator, target_evaluator)

          allow_next_instance_of(Security::ScanResultPolicies::VulnerabilitiesCountService) do |svc|
            allow(svc).to receive(:execute).and_return({ count: 3, exceeded_allowed_count: false })
          end
        end

        it 'does not add newly detected count to total for pre-existing group' do
          execute

          expect(report_approver_rule.reload.approvals_required).to eq(0)
        end
      end

      context 'when mixed state group includes newly detected and does not exceed allowed via pre-existing' do
        let(:vulnerability_states) { %w[detected new_needs_triage] }
        let(:vulnerabilities_allowed) { 0 }
        let(:new_finding_uuids) { Array.new(3) { SecureRandom.uuid } }

        let_it_be(:atomic_policy_rule_mixed_newly_detected) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              { 'type' => 'dependency_scanning', 'vulnerability_attributes' => { 'fix_available' => true } }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected new_needs_triage],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: atomic_policy_rule_mixed_newly_detected
          )
        end

        let(:source_group_result) do
          Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: new_finding_uuids,
            vulnerabilities_allowed: nil,
            vulnerability_states: %w[detected new_needs_triage]
          )
        end

        let(:target_group_result) do
          Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: [],
            vulnerabilities_allowed: nil,
            vulnerability_states: %w[detected new_needs_triage]
          )
        end

        before do
          source_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [source_group_result])
          target_evaluator = instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator,
            grouped_results: [target_group_result])

          allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new)
            .and_return(source_evaluator, target_evaluator)

          allow_next_instance_of(Security::ScanResultPolicies::VulnerabilitiesCountService) do |svc|
            allow(svc).to receive(:execute).and_return({ count: 0, exceeded_allowed_count: false })
          end
        end

        it 'adds newly detected count to total' do
          execute

          expect(report_approver_rule.reload.approvals_required).not_to eq(0)
        end

        context 'when the newly detected findings already exist as vulnerabilities' do
          let(:vulnerabilities_allowed) { new_finding_uuids.count }

          before do
            allow(Security::ScanResultPolicies::VulnerabilitiesCountService).to receive(:new).and_call_original

            new_finding_uuids.each do |uuid|
              create(:vulnerabilities_finding, project: project, scanner: scanner, uuid: uuid,
                vulnerability: create(:vulnerability, project: project))
            end
          end

          it_behaves_like 'sets approvals_required to 0'
        end
      end

      context 'with dependency settings' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }
        let(:severity_levels) { %w[critical] }
        let(:scanner_settings) { { 'dependency_change' => 'introduced' } }
        let(:dependency_policy_rule) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [{ 'type' => 'dependency_scanning' }.merge(scanner_settings)],
            'severity_levels' => %w[critical],
            'vulnerability_states' => %w[new_needs_triage new_dismissed],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: dependency_policy_rule
          )
        end

        let(:source_sbom) { {} }
        let(:target_sbom) { { direct: [%w[requests 2.31.0]] } }

        before do
          create(:security_finding, scan: pipeline_scan, scanner: scanner, severity: 'critical',
            uuid: SecureRandom.uuid,
            finding_data: {
              location: {
                file: 'requirements.txt', dependency: { package: { name: 'requests' }, version: '2.31.0' }
              }
            })

          create_sbom_build(pipeline, **source_sbom) if source_sbom.present?
          create_sbom_build(target_pipeline, **target_sbom) if target_sbom.present?
        end

        context 'when the vulnerable component is unchanged from the target branch' do
          it_behaves_like 'sets approvals_required to 0'
        end

        context 'when the vulnerable component is introduced by the merge request' do
          let(:target_sbom) { { direct: [%w[requests 2.30.0]] } }

          it_behaves_like 'does not update approvals_required'

          it 'passes the dependency filter to the source evaluation only', :aggregate_failures do
            allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new).and_call_original

            execute

            expect(Security::ScanResultPolicies::GroupedFindingsEvaluator).to have_received(:new)
              .with(project, pipeline,
                hash_including(dependency_filter: an_instance_of(Security::ScanResultPolicies::DependencyFilter)))
            expect(Security::ScanResultPolicies::GroupedFindingsEvaluator).to have_received(:new)
              .with(project, target_pipeline, hash_including(dependency_filter: nil))
          end
        end

        context 'with dependency_type' do
          let(:scanner_settings) { { 'dependency_type' => 'direct' } }

          context 'when the component is transitive in the merge request' do
            let(:source_sbom) { { direct: [%w[a 1]], transitive: [%w[requests 2.31.0]] } }

            it_behaves_like 'sets approvals_required to 0'
          end

          context 'when the component is direct in the merge request' do
            let(:source_sbom) { { direct: [%w[requests 2.31.0]] } }

            it_behaves_like 'does not update approvals_required'
          end

          context 'when only another pipeline on the same sha has the SBOM' do
            let(:source_sbom) { {} }

            before do
              sibling = create(:ee_ci_pipeline, :success, project: project, ref: pipeline.ref, sha: pipeline.sha,
                source: :merge_request_event, merge_request: merge_request)
              create_sbom_build(sibling, direct: [%w[a 1]], transitive: [%w[requests 2.31.0]])
            end

            it_behaves_like 'sets approvals_required to 0'
          end
        end

        context 'when the latest target pipeline has no SBOM but another one on the same sha has' do
          before do
            create(:ee_ci_pipeline, :success, :with_dependency_scanning_report, project: project,
              ref: target_pipeline.ref, sha: target_pipeline.sha, source: :schedule)
          end

          it_behaves_like 'sets approvals_required to 0'
        end
      end

      context 'with dependency settings and previously existing states' do
        let(:vulnerability_states) { %w[new_needs_triage detected] }
        let(:vulnerabilities_allowed) { 0 }
        let(:detected_uuid) { SecureRandom.uuid }

        let_it_be(:dependency_states_policy_rule) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [{ 'type' => 'dependency_scanning', 'dependency_change' => 'introduced' }],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[new_needs_triage detected],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: scan_result_policy_read,
            approval_policy_rule: dependency_states_policy_rule
          )
        end

        before do
          # The filter dropped the detected finding on an unchanged dependency from the source group.
          source_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(
            uuids: [], dependency_filtered: dependency_filtered
          )
          target_group = Security::ScanResultPolicies::GroupedFindingsEvaluator::GroupResult.new(uuids: [detected_uuid])

          allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new).and_return(
            instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator, grouped_results: [source_group]),
            instance_double(Security::ScanResultPolicies::GroupedFindingsEvaluator, grouped_results: [target_group])
          )

          allow(Security::ScanResultPolicies::VulnerabilitiesCountService).to receive(:new) do |uuids:, **|
            instance_double(Security::ScanResultPolicies::VulnerabilitiesCountService,
              execute: { count: uuids.size, exceeded_allowed_count: false })
          end
        end

        context 'when the group is dependency filtered' do
          let(:dependency_filtered) { true }

          it 'does not count the target-only detected finding' do
            execute

            expect(report_approver_rule.reload.approvals_required).to eq(0)
          end
        end

        context 'when the group is not dependency filtered' do
          let(:dependency_filtered) { false }

          it_behaves_like 'does not update approvals_required'
        end
      end

      context 'when no target pipeline exists' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        before do
          allow_next_instance_of(described_class) do |svc|
            allow(svc).to receive(:target_pipeline).and_return(nil)
          end

          Array.new(3) { SecureRandom.uuid }.each do |uuid|
            create(:security_finding, :with_finding_data, scan: pipeline_scan, scanner: scanner,
              severity: 'high', uuid: uuid)
          end
        end

        it_behaves_like 'does not update approvals_required'
      end

      context 'when related pipeline ids are blank' do
        let(:vulnerability_states) { %w[new_needs_triage new_dismissed] }
        let(:vulnerabilities_allowed) { 0 }

        before do
          allow_next_instance_of(described_class) do |svc|
            allow(svc).to receive_messages(related_source_pipeline_ids: [], enforce_scans_presence!: false)
          end
        end

        it 'excludes related_pipeline_ids from source evaluator params' do
          allow(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new)
            .with(anything, target_pipeline, a_kind_of(Hash))
            .and_call_original

          expect(Security::ScanResultPolicies::GroupedFindingsEvaluator).to receive(:new)
            .with(anything, pipeline, hash_not_including(:related_pipeline_ids)).once
            .and_call_original

          execute
        end
      end

      context 'when approval rule has no scan_result_policy_read' do
        let(:vulnerability_states) { %w[detected new_needs_triage] }
        let(:vulnerabilities_allowed) { 0 }

        let_it_be(:atomic_policy_rule_no_policy_read) do
          create(:approval_policy_rule, :scan_finding, content: {
            'type' => 'scan_finding',
            'branches' => [],
            'scanners' => [
              {
                'type' => 'dependency_scanning',
                'vulnerability_attributes' => { 'fix_available' => true }
              }
            ],
            'severity_levels' => %w[high],
            'vulnerability_states' => %w[detected new_needs_triage],
            'vulnerabilities_allowed' => 0
          })
        end

        let!(:report_approver_rule) do
          create(:report_approver_rule, :scan_finding,
            merge_request: merge_request,
            approvals_required: approvals_required,
            scanners: scanners,
            vulnerabilities_allowed: vulnerabilities_allowed,
            severity_levels: severity_levels,
            vulnerability_states: vulnerability_states,
            scan_result_policy_read: nil,
            approval_policy_rule: atomic_policy_rule_no_policy_read
          )
        end

        it 'does not raise an error' do
          expect { execute }.not_to raise_error
        end
      end
    end
  end
end
