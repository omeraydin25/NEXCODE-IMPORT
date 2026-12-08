# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::EnforcementService, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user) }

  # Counters are buffered, so assertions about persisted rows have to flush first.
  def flush_activity_stats
    Security::DependencyFirewall::FlushActivityStatsWriteBufferCronWorker.new.perform
  end

  # Creates a valid Security::Policy record for the dependency_firewall_policy type and links it
  # to the project so project.security_policies finds it, mirroring the PolicyEvaluator spec helper.
  def create_firewall_policy(
    name:, rules:, enforcement_type: 'enforced', policy_index: 0,
    bypass_settings: { users: [], access_tokens: [] }
  )
    policy_config = Security::OrchestrationPolicyConfiguration.find_by(project: project) ||
      create(:security_orchestration_policy_configuration, project: project)

    policy = create(:security_policy, :dependency_firewall_policy,
      security_orchestration_policy_configuration: policy_config,
      name: name,
      policy_index: policy_index,
      linked_projects: [project],
      content: {
        name: name,
        enabled: true,
        enforcement_type: enforcement_type,
        rules: rules,
        bypass_settings: bypass_settings
      })

    Array.wrap(policy.content&.deep_symbolize_keys&.dig(:rules)).each_with_index do |rule_hash, index|
      create(:dependency_firewall_policy_rule,
        security_policy: policy,
        rule_index: index,
        type: Security::DependencyFirewallPolicyRule.types[rule_hash[:type]],
        content: rule_hash.except(:type))
    end

    policy
  end

  describe '.new' do
    it 'is private' do
      expect { described_class.new }.to raise_error(NoMethodError, /private method [`']new' called/)
    end
  end

  describe '.firewall_check' do
    let(:pkg_type) { 'npm' }
    let(:name) { 'lodash' }
    let(:version) { '4.17.21' }
    let(:operation) { described_class::PACKAGE_DOWNLOAD }

    # A policy that ran and matched nothing: the plain allow. Distinct from an empty result set, which
    # means no rule ran and so is not recorded anywhere.
    let(:plain_allow_results) { [{ policy_name: 'Allow Policy', action: :allowed, reason: :no_matches }] }

    subject(:firewall_check) do
      described_class.firewall_check(project: project, pkg_type: pkg_type, name: name, version: version,
        operation: operation, current_user: current_user)
    end

    context 'when project is nil' do
      let(:project) { nil }

      before do
        stub_feature_flags(dependency_firewall_access: true)
      end

      it 'raises ArgumentError' do
        expect { firewall_check }.to raise_error(ArgumentError, /DependencyFirewall: project is nil/)
      end
    end

    context 'when project is valid', :saas_dependency_firewall do
      context 'when feature flag is disabled' do
        before do
          stub_feature_flags(dependency_firewall_access: false)
        end

        it 'returns success with allowed status' do
          expect(firewall_check).to be_success
          expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
        end
      end

      context 'when project is not licensed' do
        before do
          stub_feature_flags(dependency_firewall_access: true)
          allow(project).to receive(:licensed_feature_available?).with(:dependency_firewall).and_return(false)
        end

        it 'returns success with allowed status' do
          expect(firewall_check).to be_success
          expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
        end
      end

      context 'when namespace setting is disabled' do
        before do
          allow(project).to receive(:licensed_feature_available?).with(:dependency_firewall).and_return(true)
          namespace_settings = project.root_ancestor.namespace_settings ||
            project.root_ancestor.create_namespace_settings!
          namespace_settings.update!(dependency_firewall_enabled: false)
        end

        it 'returns success with allowed status', :aggregate_failures do
          expect(firewall_check).to be_success
          expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
        end
      end

      context 'when project is licensed', :clean_gitlab_redis_shared_state, :clean_gitlab_redis_cache do
        before do
          allow(project).to receive(:licensed_feature_available?).with(:dependency_firewall).and_return(true)
          namespace_settings = project.root_ancestor.namespace_settings ||
            project.root_ancestor.create_namespace_settings!
          namespace_settings.update!(dependency_firewall_enabled: true)
          allow_next_instance_of(Security::DependencyFirewall::CreateAuditEventsService) do |svc|
            allow(svc).to receive(:execute)
          end
          allow_next_instance_of(Security::DependencyFirewall::AuditBypassesService) do |svc|
            allow(svc).to receive(:execute)
          end
        end

        context 'when pkg_type is blank' do
          where(:pkg_type) { [[''], [nil]] }

          with_them do
            it 'raises ArgumentError' do
              expect { firewall_check }.to raise_error(ArgumentError, /DependencyFirewall: pkg_type is blank/)
            end
          end
        end

        context 'when name is blank' do
          where(:name) { [[''], [nil]] }

          with_them do
            it 'raises ArgumentError' do
              expect { firewall_check }.to raise_error(ArgumentError, /DependencyFirewall: name is blank/)
            end
          end
        end

        context 'when version is nil (e.g. metadata package)' do
          let(:version) { nil }

          it 'allows the check to proceed' do
            expect(firewall_check).to be_success
            expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
          end
        end

        context 'when operation is invalid' do
          where(:operation) { [[999], [nil]] }

          with_them do
            it 'raises ArgumentError' do
              expect { firewall_check }.to raise_error(ArgumentError, /DependencyFirewall: operation/)
            end
          end
        end

        context 'when operation is valid' do
          where(:operation_type) do
            [
              [described_class::PACKAGE_DOWNLOAD],
              [described_class::PACKAGE_UPLOAD],
              [described_class::CONTAINER_PULL],
              [described_class::CONTAINER_PUSH],
              [described_class::PACKAGE_FORWARDED]
            ]
          end

          with_them do
            let(:operation) { operation_type }

            before do
              allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'MIT' }])
              end
            end

            it 'returns success with allowed status' do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when tracking dependency firewall events' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'MIT' }])
              end
            end

            context 'when package is allowed (no policy match)' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end
              end

              it 'tracks event with SUCCESS_ALLOWED outcome' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user,
                  hash_including(
                    outcome: described_class::SUCCESS_ALLOWED,
                    operation: described_class::PACKAGE_DOWNLOAD,
                    rule_type: nil
                  )
                ).and_return(double)

                firewall_check
              end

              it 'records allowed activity with no rule (NULL rule_id)' do
                expect do
                  firewall_check
                  flush_activity_stats
                end.to change {
                  Security::DependencyFirewallActivityStat
                    .where(project_id: project.id, dependency_firewall_policy_rule_id: nil, outcome: :allowed)
                    .sum(:count)
                }.by(1)
              end

              it 'issues no write to the activity stats table on the enforcement path' do
                recorder = ActiveRecord::QueryRecorder.new { firewall_check }

                writes = recorder.log.select do |sql|
                  sql.include?('dependency_firewall_activity_stats') && sql.match?(/\b(INSERT|UPDATE|DELETE)\b/i)
                end

                expect(writes).to be_empty
              end
            end

            context 'when a session id is supplied' do
              subject(:firewall_check_with_session) do
                described_class.firewall_check(project: project, pkg_type: pkg_type, name: name, version: version,
                  operation: operation, current_user: current_user, session_id: session_id)
              end

              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end
              end

              # Sanitizing lives here rather than in one caller: the keyword is public, ten Package
              # Registry paths reach it directly, and neither recorder revalidates.
              context 'when it does not conform' do
                where(:case_name, :session_id) do
                  [
                    ['a disallowed character', 'run abc'],
                    ['an over-length value', 'a' * 256],
                    ['an empty string', ''],
                    ['invalid UTF-8 bytes', +"run\xFF"]
                  ]
                end

                with_them do
                  it 'reaches neither recorder' do
                    event_double = instance_double(Security::DependencyFirewall::CreateEventService,
                      execute: nil)
                    expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                      project, current_user, hash_including(session_id: nil)
                    ).and_return(event_double)

                    audit_double = instance_double(Security::DependencyFirewall::CreateAuditEventsService,
                      execute: nil)
                    expect(Security::DependencyFirewall::CreateAuditEventsService).to receive(:new).with(
                      hash_including(session_id: nil)
                    ).and_return(audit_double)

                    firewall_check_with_session
                  end
                end
              end

              context 'when present' do
                let(:session_id) { 'run-abc-123' }

                it 'includes it in the analytics event params' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user, hash_including(session_id: 'run-abc-123')
                  ).and_return(double)

                  firewall_check_with_session
                end
              end

              context 'when nil' do
                let(:session_id) { nil }

                it 'forwards the nil for the recorder to drop' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user, hash_including(session_id: nil)
                  ).and_return(double)

                  firewall_check_with_session
                end
              end

              context 'when passing it to the audit event' do
                let(:session_id) { 'run-abc-123' }

                where(:case_name, :evaluator_results) do
                  [
                    ['a recorded allow', nil],
                    ['blocked', [{ policy_name: 'Block Policy', action: :denied, reason: :evaluation }]],
                    ['warned', [{ policy_name: 'Warn Policy', action: :warned, reason: :evaluation }]],
                    ['a bypass allow', [{ policy_name: 'Block Policy', action: :allowed, reason: :user_bypassed }]]
                  ]
                end

                with_them do
                  before do
                    next unless evaluator_results

                    allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                      allow(ev).to receive(:evaluate).and_return(evaluator_results)
                    end
                  end

                  it 'includes it in the audit event' do
                    double = instance_double(Security::DependencyFirewall::CreateAuditEventsService, execute: nil)
                    expect(Security::DependencyFirewall::CreateAuditEventsService).to receive(:new).with(
                      hash_including(session_id: 'run-abc-123')
                    ).and_return(double)

                    firewall_check_with_session
                  end
                end
              end
            end

            context 'when package is blocked' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return([
                    { policy_name: 'Block Policy', action: :denied, reason: :evaluation }
                  ])
                end
              end

              it 'tracks event with SUCCESS_BLOCKED outcome' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user,
                  hash_including(outcome: described_class::SUCCESS_BLOCKED, rule_type: nil)
                ).and_return(double)

                firewall_check
              end

              context 'when a malicious rule caused the block' do
                before do
                  allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                    allow(ev).to receive(:evaluate).and_return([
                      {
                        policy_name: 'Block Policy', action: :denied, reason: :evaluation,
                        matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'malicious' })
                      }
                    ])
                  end
                end

                it 'passes the rule type to the event service' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user,
                    hash_including(outcome: described_class::SUCCESS_BLOCKED, rule_type: 'malicious')
                  ).and_return(double)

                  firewall_check
                end
              end
            end

            context 'when package is warned' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return([
                    { policy_name: 'Warn Policy', action: :warned, reason: :evaluation }
                  ])
                end
              end

              it 'tracks event with SUCCESS_WARNING outcome' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user,
                  hash_including(outcome: described_class::SUCCESS_WARNING, rule_type: nil)
                ).and_return(double)

                firewall_check
              end

              context 'when a package version rule caused the warning' do
                before do
                  allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                    allow(ev).to receive(:evaluate).and_return([
                      {
                        policy_name: 'Warn Policy', action: :warned, reason: :evaluation,
                        matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'package_version' })
                      }
                    ])
                  end
                end

                it 'passes the rule type to the event service' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user,
                    hash_including(outcome: described_class::SUCCESS_WARNING, rule_type: 'package_version')
                  ).and_return(double)

                  firewall_check
                end
              end

              it 'records warned activity' do
                expect do
                  firewall_check
                  flush_activity_stats
                end.to change {
                  Security::DependencyFirewallActivityStat
                    .where(project_id: project.id, outcome: :warned)
                    .sum(:count)
                }.by(1)
              end
            end

            context 'when a matched rule records dashboard activity' do
              let_it_be(:rule) { create(:dependency_firewall_policy_rule) }

              let(:matched_rule) do
                Security::DependencyFirewallPolicies::Rule.new(type: 'license', rule_id: rule.id)
              end

              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return([
                    { policy_name: 'Block Policy', action: :denied, reason: :evaluation, matched_rule: matched_rule }
                  ])
                end
              end

              it 'increments the blocked activity counter for the rule and project', :aggregate_failures do
                expect do
                  firewall_check
                  flush_activity_stats
                end.to change {
                  Security::DependencyFirewallActivityStat
                    .where(dependency_firewall_policy_rule_id: rule.id, project_id: project.id)
                    .sum(:count)
                }.by(1)

                expect(
                  Security::DependencyFirewallActivityStat
                    .where(dependency_firewall_policy_rule_id: rule.id, project_id: project.id)
                    .order(:id)
                    .last
                ).to have_attributes(outcome: 'blocked')
              end
            end

            context 'when a real persisted rule drives attribution end-to-end' do
              # Unlike the mocked contexts above, this drives an unmocked PolicyEvaluator against a
              # real persisted policy + rule, exercising the full attribution chain:
              # DependencyFirewallPolicy#rules threads rule_id -> evaluator sets matched_rule ->
              # record_activity persists dependency_firewall_policy_rule_id.
              let_it_be(:policy_config) do
                create(:security_orchestration_policy_configuration, project: project)
              end

              let(:persisted_rule) do
                policy = create(:security_policy, :dependency_firewall_policy,
                  security_orchestration_policy_configuration: policy_config,
                  name: 'e2e-policy',
                  policy_index: 0,
                  linked_projects: [project],
                  content: {
                    name: 'e2e-policy',
                    enabled: true,
                    enforcement_type: 'enforced',
                    rules: [{ type: 'license', denied: [{ name: 'MIT' }] }],
                    bypass_settings: { users: [], access_tokens: [] }
                  })

                create(:dependency_firewall_policy_rule,
                  security_policy: policy,
                  rule_index: 0,
                  type: Security::DependencyFirewallPolicyRule.types[:license],
                  content: { denied: [{ name: 'MIT' }] })
              end

              before do
                persisted_rule
              end

              it 'records blocked activity against the persisted rule id', :aggregate_failures do
                expect do
                  firewall_check
                  flush_activity_stats
                end.to change {
                  Security::DependencyFirewallActivityStat
                    .where(project_id: project.id, outcome: :blocked)
                    .sum(:count)
                }.by(1)

                expect(
                  Security::DependencyFirewallActivityStat
                    .where(project_id: project.id, outcome: :blocked)
                    .order(:id)
                    .last
                ).to have_attributes(dependency_firewall_policy_rule_id: persisted_rule.id)
              end
            end

            context 'when recording prevented packages for the dashboard ledger' do
              let(:ledger) { Security::DependencyFirewallPreventedPackage }
              let(:purl) { "pkg:#{pkg_type}/#{name}@#{version}" }

              def flush_prevented_packages
                Security::DependencyFirewall::FlushPreventedPackagesWriteBufferCronWorker.new.perform
              end

              def stub_evaluator(results)
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(results)
                end
              end

              def rule(type, exceptions: nil)
                Security::DependencyFirewallPolicies::Rule.new({ type: type, exceptions: exceptions }.compact)
              end

              def denied_result(rules, action: :denied)
                {
                  policy_name: 'Ledger Policy', action: action, reason: :evaluation,
                  matched_rule: rules.first, matched_rules: rules
                }
              end

              context 'when a license rule blocks end-to-end (unmocked evaluator)' do
                before do
                  create_firewall_policy(name: 'ledger-e2e',
                    rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                end

                it 'records the package once with block timestamps and no severity', :aggregate_failures do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.count).to eq(1)
                  expect(ledger.last).to have_attributes(
                    project_id: project.id,
                    rule_type: 'license',
                    identifier: purl,
                    severity: nil,
                    last_warned_at: nil
                  )
                  expect(ledger.last.last_blocked_at).to be_present
                end
              end

              context 'when a risk_severity rule blocks with an excepted advisory' do
                let(:fetched_vulnerabilities) do
                  [
                    { id: 'CVE-2099-0001', severity: 'high' },
                    { id: 'CVE-2099-0002', severity: 'critical' },
                    { id: 'CVE-2099-0003', severity: 'none' }
                  ]
                end

                before do
                  allow_next_instance_of(Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                    allow(svc).to receive(:execute).and_return(fetched_vulnerabilities)
                  end
                  # The critical advisory is excepted, so the recorded max must fall back to high.
                  stub_evaluator([
                    denied_result([rule('risk_severity', exceptions: [{ id: 'CVE-2099-0002' }])])
                  ])
                end

                it 'records the max non-excepted severity, normalizing unlisted values to unknown' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.last).to have_attributes(rule_type: 'risk_severity', severity: 'high')
                end
              end

              context 'when a risk_severity rule blocks' do
                before do
                  allow_next_instance_of(Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                    allow(svc).to receive(:execute).and_return([{ id: 'CVE-2099-0001', severity: 'critical' }])
                  end
                  stub_evaluator([denied_result([rule('risk_severity')])])
                end

                it 'records the max severity of the fetched vulnerabilities' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.last).to have_attributes(rule_type: 'risk_severity', severity: 'critical')
                end
              end

              context 'when one policy denies through rules of two types' do
                before do
                  stub_evaluator([denied_result([rule('license'), rule('malicious')])])
                end

                it 'records one ledger row per rule type, not just the first match' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.pluck(:rule_type)).to contain_exactly('license', 'malicious')
                end
              end

              context 'when a deny entry in a warn policy matches and another policy blocks' do
                before do
                  create_firewall_policy(name: 'entry-warn', enforcement_type: 'warn',
                    rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
                  create_firewall_policy(name: 'license-block', policy_index: 1,
                    rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                end

                it 'records the license block and the warned deny entry' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.all).to contain_exactly(
                    have_attributes(rule_type: 'license', last_warned_at: nil),
                    have_attributes(rule_type: 'package_version', last_blocked_at: nil)
                  )
                end
              end

              context 'when a deny entry and another policy both block' do
                before do
                  create_firewall_policy(name: 'license-block',
                    rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                  create_firewall_policy(name: 'entry-block', policy_index: 1,
                    rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
                end

                it 'records both rules' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.pluck(:rule_type)).to contain_exactly('license', 'package_version')
                end
              end

              context 'when a deny entry and another policy both warn' do
                before do
                  create_firewall_policy(name: 'license-warn', enforcement_type: 'warn',
                    rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                  create_firewall_policy(name: 'entry-warn', enforcement_type: 'warn', policy_index: 1,
                    rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
                end

                it 'records both rules as warned' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.all).to contain_exactly(
                    have_attributes(rule_type: 'license', last_blocked_at: nil),
                    have_attributes(rule_type: 'package_version', last_blocked_at: nil)
                  )
                end
              end

              context 'when a matched rule has a type the ledger enum does not know' do
                before do
                  stub_evaluator([denied_result([rule('unmapped'), rule('malicious')])])
                end

                it 'skips that rule instead of recording it under another type' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.pluck(:rule_type)).to contain_exactly('malicious')
                end
              end

              context 'when the policy warns instead of blocking' do
                before do
                  stub_evaluator([denied_result([rule('license')], action: :warned)])
                end

                it 'records warn timestamps without a block', :aggregate_failures do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.last.last_warned_at).to be_present
                  expect(ledger.last.last_blocked_at).to be_nil
                end
              end

              context 'when the package is allowed' do
                before do
                  stub_evaluator([{ policy_name: 'Allow Policy', action: :allowed, reason: :no_matches }])
                end

                it 'records nothing' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.count).to eq(0)
                end
              end

              context 'when the purl exceeds the ledger identifier limit' do
                let(:name) { 'a' * 600 }

                before do
                  stub_evaluator([denied_result([rule('license')])])
                end

                it 'records nothing rather than staging an entry the flush cannot persist', :aggregate_failures do
                  expect(firewall_check).to be_error

                  flush_prevented_packages

                  expect(ledger.count).to eq(0)
                end
              end

              context 'when a multibyte purl is within the character limit but over it in bytes' do
                let(:name) { 'é' * 300 }

                before do
                  stub_evaluator([denied_result([rule('license')])])
                end

                it 'records it, since the identifier limit counts characters' do
                  firewall_check
                  flush_prevented_packages

                  expect(ledger.pluck(:identifier)).to contain_exactly(purl)
                end
              end

              context 'when buffering the ledger entry raises' do
                before do
                  stub_evaluator([denied_result([rule('license')])])
                  allow(Security::DependencyFirewallPreventedPackage)
                    .to receive(:write_buffer).and_raise(StandardError, 'redis gone')
                end

                it 'does not break enforcement and reports the error', :aggregate_failures do
                  expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
                    instance_of(StandardError), hash_including(project_id: project.id)
                  )

                  result = firewall_check

                  expect(result).to be_error
                  expect(result.reason).to eq(described_class::SUCCESS_BLOCKED)
                end
              end
            end

            context 'when recording activity raises' do
              let(:evaluator_results) do
                [{ policy_name: 'Block Policy', action: :denied, reason: :evaluation }]
              end

              before do
                allow(Security::DependencyFirewall::CreateEventService).to receive(:new).and_return(
                  instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                )
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(evaluator_results)
                end
                allow(Security::DependencyFirewallActivityStat)
                  .to receive(:increment!).and_raise(StandardError, 'counter unavailable')
              end

              it 'does not break enforcement and reports the error', :aggregate_failures do
                expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
                  instance_of(StandardError),
                  hash_including(project_id: project.id, outcome: :blocked, rule_id: nil)
                )

                result = firewall_check

                expect(result).to be_error
                expect(result.reason).to eq(described_class::SUCCESS_BLOCKED)
              end

              context 'when a rule matched' do
                let(:matched_rule) do
                  instance_double(Security::DependencyFirewallPolicies::Rule, rule_id: 424242, type: 'license',
                    package_version_rule?: false)
                end

                let(:evaluator_results) do
                  [{
                    policy_name: 'Block Policy', action: :denied, reason: :evaluation,
                    matched_rule: matched_rule
                  }]
                end

                it 'carries the matched rule id in the error context' do
                  expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
                    instance_of(StandardError),
                    hash_including(rule_id: 424242)
                  )

                  firewall_check
                end
              end
            end

            context 'when no licenses are found for the package' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                  allow(svc).to receive(:execute).and_return([])
                end
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end
              end

              it 'still invokes the evaluator and tracks SUCCESS_ALLOWED when it allows' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user,
                  hash_including(outcome: described_class::SUCCESS_ALLOWED)
                ).and_return(double)

                firewall_check
              end
            end

            context 'with a package operation' do
              it 'includes purl in event params' do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end

                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user, hash_including(purl: "pkg:npm/lodash@4.17.21")
                ).and_return(double)

                firewall_check
              end
            end

            context 'when tracking the operation' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end
              end

              context 'when the operation is a package forward' do
                let(:operation) { described_class::PACKAGE_FORWARDED }

                it 'tracks the event with the forwarded operation' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user, hash_including(operation: described_class::PACKAGE_FORWARDED)
                  ).and_return(double)

                  firewall_check
                end
              end

              context 'when the operation is not a package forward' do
                let(:operation) { described_class::PACKAGE_DOWNLOAD }

                it 'tracks the event with the package download operation' do
                  double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                  expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                    project, current_user, hash_including(operation: described_class::PACKAGE_DOWNLOAD)
                  ).and_return(double)

                  firewall_check
                end
              end
            end

            context 'with a container operation' do
              let(:operation) { described_class::CONTAINER_PULL }
              let(:pkg_type) { 'docker' }
              let(:name) { 'cassandra' }
              let(:version) { 'sha256:244fd47e07d1004f0aed9c' }

              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return(plain_allow_results)
                end
              end

              it 'includes purl in event params' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user,
                  hash_including(purl: "pkg:docker/cassandra@sha256:244fd47e07d1004f0aed9c")
                ).and_return(double)

                firewall_check
              end
            end

            context 'when both denied and warned results are present' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return([
                    { policy_name: 'Warn Policy', action: :warned, reason: :evaluation },
                    { policy_name: 'Block Policy', action: :denied, reason: :evaluation }
                  ])
                end
              end

              it 'tracks SUCCESS_BLOCKED outcome (denied takes priority over warned)' do
                double = instance_double(Security::DependencyFirewall::CreateEventService, execute: nil)
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                  project, current_user, hash_including(outcome: described_class::SUCCESS_BLOCKED)
                ).and_return(double)

                firewall_check
              end
            end

            context 'when a package_version deny rule in a warn policy matches and another policy blocks' do
              before do
                create_firewall_policy(name: 'entry-warn', enforcement_type: 'warn',
                  rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
                create_firewall_policy(name: 'license-block', policy_index: 1,
                  rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
              end

              it 'blocks with the other policy as the reason' do
                expect(firewall_check).to have_attributes(
                  reason: described_class::SUCCESS_BLOCKED,
                  message: "Package '#{name}' violates 'license-block' policy (license rule)"
                )
              end
            end

            context 'when deny entries match in a warn policy and in an enforced policy' do
              before do
                create_firewall_policy(name: 'entry-warn', enforcement_type: 'warn',
                  rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
                create_firewall_policy(name: 'entry-block', policy_index: 1,
                  rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
              end

              it 'blocks' do
                expect(firewall_check).to have_attributes(
                  reason: described_class::SUCCESS_BLOCKED,
                  message: "Package '#{name}' violates 'entry-block' policy (package version rule)"
                )
              end
            end

            context 'when the evaluator returns a license block before a package_version block' do
              before do
                allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                  allow(ev).to receive(:evaluate).and_return([
                    { policy_name: 'License Policy', action: :denied, reason: :evaluation,
                      matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'license' }) },
                    { policy_name: 'Version Policy', action: :denied, reason: :evaluation,
                      matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'package_version' }) }
                  ])
                end
              end

              it 'names the package_version policy' do
                expect(firewall_check.message)
                  .to eq("Package '#{name}' violates 'Version Policy' policy (package version rule)")
              end
            end

            context 'when a deny entry and a license rule listed before it both block' do
              before do
                create_firewall_policy(name: 'license-block',
                  rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                create_firewall_policy(name: 'entry-block', policy_index: 1,
                  rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
              end

              it 'blocks with the deny entry as the reason' do
                expect(firewall_check).to have_attributes(
                  reason: described_class::SUCCESS_BLOCKED,
                  message: "Package '#{name}' violates 'entry-block' policy (package version rule)"
                )
              end
            end

            context 'when a deny entry and a license rule listed before it both warn' do
              before do
                create_firewall_policy(name: 'license-warn', enforcement_type: 'warn',
                  rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
                create_firewall_policy(name: 'entry-warn', enforcement_type: 'warn', policy_index: 1,
                  rules: [{ type: 'package_version', denied: [{ name: name, version: version }] }])
              end

              it 'warns with the deny entry as the reason' do
                expect(firewall_check.payload).to include(
                  status: described_class::SUCCESS_WARNING,
                  message: "Package '#{name}' violates 'entry-warn' policy (package version rule)"
                )
              end
            end

            context 'when feature is disabled (project not licensed)' do
              before do
                allow(project).to receive(:licensed_feature_available?).with(:dependency_firewall).and_return(false)
              end

              it 'does not track any event' do
                expect(Security::DependencyFirewall::CreateEventService).not_to receive(:new)

                firewall_check
              end
            end
          end

          context 'when the package does not exist in the package metadata database' do
            let(:pkg_type) { 'maven' }
            let(:name) { 'unknown-lib' }
            let(:version) { '1.0.0' }
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            it 'returns allowed when licenses cannot be determined' do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when the package exists in the package metadata database' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            where(:pkg_type, :name, :version) do
              [
                ['maven', 'trivial-lib', '1.0.0'],
                ['maven', 'commons-lang3', '3.12.0'],
                ['npm', 'lodash', '4.17.21']
              ]
            end

            with_them do
              before do
                create(:pm_package,
                  name: name,
                  purl_type: pkg_type,
                  other_licenses: [{ license_names: ['Apache-2.0'], versions: [version] }])
              end

              it 'succeeds after fetching license data' do
                expect(firewall_check).to be_success
                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
              end
            end
          end

          context 'when vulnerabilities are fetched' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:fetched_vulnerabilities) do
              [{ id: 'CVE-2099-0001', severity: 'high' }]
            end

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return(fetched_vulnerabilities)
              end
            end

            it 'forwards them to the PolicyEvaluator under :vulnerabilities', :aggregate_failures do
              expect_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |evaluator|
                expect(evaluator).to receive(:evaluate)
                  .with(name, hash_including(vulnerabilities: fetched_vulnerabilities))
                  .and_return([])
              end

              firewall_check
            end
          end

          context 'when malicious data is fetched' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:fetched_malicious) { [{ advisory: build(:pm_malware_advisory, advisory_xid: 'MAL-0001') }] }

            before do
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageMaliciousService) do |svc|
                allow(svc).to receive(:execute).and_return(fetched_malicious)
              end
            end

            it 'forwards them to the PolicyEvaluator under :malicious_packages', :aggregate_failures do
              expect_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |evaluator|
                expect(evaluator).to receive(:evaluate)
                  .with(name, hash_including(malicious_packages: [{ advisory_xid: 'MAL-0001' }]))
                  .and_return([])
              end

              firewall_check
            end
          end

          context 'when looking up the package release date' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:release_date_service_class) { ::Security::DependencyFirewall::FetchPackageReleaseDateService }

            before do
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
            end

            # Age rules cannot be persisted until the rule type enum has an age value, so the
            # evaluator is told whether one applies.
            def expect_evaluation(release_date_required:, release_date:)
              expect_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |evaluator|
                allow(evaluator).to receive(:release_date_required?).and_return(release_date_required)
                expect(evaluator).to receive(:evaluate)
                  .with(name, hash_including(release_date: release_date))
                  .and_return([])
              end
            end

            context 'when an age rule applies' do
              it 'passes the looked up release date to the PolicyEvaluator', :aggregate_failures do
                found = release_date_service_class::Result.new(status: :found, published_at: 2.days.ago)
                service = instance_double(release_date_service_class, execute: found)

                expect_evaluation(release_date_required: true, release_date: found)
                expect(release_date_service_class).to receive(:new)
                  .with(name: name, purl_type: pkg_type, version: version)
                  .and_return(service)

                firewall_check
              end
            end

            context 'when no age rule applies' do
              it 'does not look up the release date', :aggregate_failures do
                expect_evaluation(release_date_required: false, release_date: nil)
                expect(release_date_service_class).not_to receive(:new)

                firewall_check
              end
            end

            context 'when the request has no version' do
              where(:version) { [[nil], ['']] }

              with_them do
                it 'does not look up the release date', :aggregate_failures do
                  expect_evaluation(release_date_required: true, release_date: nil)
                  expect(release_date_service_class).not_to receive(:new)

                  firewall_check
                end
              end
            end

            it 'builds one PolicyEvaluator for the check' do
              expect(::Security::DependencyFirewall::PolicyEvaluator).to receive(:new).once.and_call_original

              firewall_check
            end

            context 'when a linked policy has an age rule' do
              let(:malicious_rule) { { type: 'malicious', denied: [{ is_malicious: true }] } }
              let(:age_rule) { { type: 'age', denied: [{ value: 3, interval: 'day' }] } }

              before do
                create_firewall_policy(name: 'age-policy', rules: [malicious_rule])

                allow(::Security::DependencyFirewallPolicies::DependencyFirewallPolicy)
                  .to receive(:new).and_wrap_original do |original, *args|
                    original.call(*args).tap do |policy|
                      allow(policy).to receive(:rules)
                        .and_return(::Security::DependencyFirewallPolicies::Rules.new([malicious_rule, age_rule]))
                    end
                  end
              end

              it 'looks up the release date with the mock and still allows the package', :aggregate_failures do
                expect(release_date_service_class).to receive(:new).and_call_original

                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
              end

              context 'when the age rule flag is off' do
                before do
                  stub_feature_flags(dependency_firewall_age_rule: false)
                end

                it 'does not look up the release date' do
                  expect(release_date_service_class).not_to receive(:new)

                  firewall_check
                end
              end
            end
          end

          context 'when an enforced policy is bypassed while another policy warns' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:malicious_rule) { { type: 'malicious', denied: [{ is_malicious: true }] } }
            let(:current_user) { create(:user, :project_bot) }
            let(:access_token) { create(:personal_access_token, user: current_user) }
            let(:enforced_policy) do
              create_firewall_policy(name: 'enforced-policy', rules: [malicious_rule], policy_index: 1,
                bypass_settings: { access_tokens: [{ id: access_token.id }] })
            end

            before do
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageMaliciousService) do |svc|
                allow(svc).to receive(:execute)
                  .and_return([{ advisory: build(:pm_malware_advisory, advisory_xid: 'MAL-0001') }])
              end
              allow_next_instance_of(::Security::DependencyFirewall::AuditBypassesService) do |svc|
                allow(svc).to receive(:execute).and_call_original
              end

              create_firewall_policy(name: 'baseline-policy', rules: [malicious_rule], enforcement_type: 'warn')
              enforced_policy
              allow(::Gitlab::Audit::Auditor).to receive(:audit)
            end

            it 'warns and records the bypass of the enforced policy', :aggregate_failures do
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_WARNING)

              expect(::Security::DependencyFirewall::CreateAuditEventsService).to have_received(:new)
                .with(hash_including(event_type: :warned, result: hash_including(policy_name: 'baseline-policy')))
              expect(::Gitlab::Audit::Auditor).to have_received(:audit).with(
                hash_including(
                  name: 'dependency_firewall_access_token_bypass',
                  author: current_user,
                  scope: enforced_policy.security_policy_management_project,
                  target: enforced_policy,
                  additional_details: hash_including(
                    project_id: project.id,
                    security_policy_id: enforced_policy.id,
                    security_policy_name: 'enforced-policy',
                    bypass_type: :access_token,
                    access_token_ids: [access_token.id],
                    purl: 'pkg:npm/lodash@4.17.21',
                    operation: 'package download'
                  )
                )
              )
            end
          end

          context 'with a malicious rule policy' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:malicious_rule) { { type: 'malicious', denied: [{ is_malicious: true }] } }

            before do
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageMaliciousService) do |svc|
                allow(svc).to receive(:execute).and_return(fetched_malicious)
              end
            end

            context 'when the package is flagged as malicious under an enforce policy' do
              let(:fetched_malicious) { [{ advisory: build(:pm_malware_advisory, advisory_xid: 'MAL-0001') }] }

              before do
                create_firewall_policy(name: 'malicious-policy', rules: [malicious_rule], enforcement_type: 'enforced')
              end

              it 'blocks the package and names the malicious package rule', :aggregate_failures do
                expect(firewall_check).to be_error
                expect(firewall_check.reason).to eq(described_class::SUCCESS_BLOCKED)
                expect(firewall_check.message)
                  .to eq("Package 'lodash' violates 'malicious-policy' policy (malicious package rule)")
              end
            end

            context 'when the package is flagged as malicious under a warn policy' do
              let(:fetched_malicious) { [{ advisory: build(:pm_malware_advisory, advisory_xid: 'MAL-0001') }] }

              before do
                create_firewall_policy(name: 'malicious-warn-policy', rules: [malicious_rule], enforcement_type: 'warn')
              end

              it 'warns', :aggregate_failures do
                expect(firewall_check).to be_success
                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_WARNING)
              end
            end

            context 'when no malicious data flags the package' do
              let(:fetched_malicious) { [] }

              before do
                create_firewall_policy(name: 'malicious-policy', rules: [malicious_rule], enforcement_type: 'enforced')
              end

              it 'allows the package', :aggregate_failures do
                expect(firewall_check).to be_success
                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
              end
            end
          end

          context 'when a package_version entry with a reason is denied' do
            let(:version) { '4.17.20' }

            before do
              create_firewall_policy(
                name: 'deny-lodash',
                rules: [{ type: 'package_version', denied: [
                  { name: 'lodash', version: '4.17.20', reason: 'CVE-123', reference_link: 'https://example.com/CVE-123' }
                ] }]
              )
            end

            it 'appends the reason to the message without the reference link', :aggregate_failures do
              expect(firewall_check).to be_error
              expect(firewall_check.message)
                .to eq("Package 'lodash' violates 'deny-lodash' policy (package version rule): CVE-123")
            end
          end

          context 'when a warn-mode package_version entry with a reason matches' do
            let(:version) { '4.17.20' }

            before do
              create_firewall_policy(
                name: 'warn-lodash',
                enforcement_type: 'warn',
                rules: [{ type: 'package_version', denied: [
                  { name: 'lodash', version: '4.17.20', reason: 'CVE-123' }
                ] }]
              )
            end

            it 'appends the reason to the warning message', :aggregate_failures do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_WARNING)
              expect(firewall_check.payload[:message])
                .to eq("Package 'lodash' violates 'warn-lodash' policy (package version rule): CVE-123")
            end
          end

          context 'when a package_version entry without a reason is denied' do
            let(:version) { '4.17.20' }

            before do
              create_firewall_policy(
                name: 'deny-lodash',
                rules: [{ type: 'package_version', denied: [{ name: 'lodash', version: '4.17.20' }] }]
              )
            end

            it 'names the rule without a reason' do
              expect(firewall_check.message)
                .to eq("Package 'lodash' violates 'deny-lodash' policy (package version rule)")
            end
          end

          context 'when the package_version flag is disabled' do
            let(:version) { '4.17.20' }

            before do
              stub_feature_flags(dependency_firewall_package_version: false)

              create_firewall_policy(
                name: 'deny-lodash',
                rules: [{ type: 'package_version', denied: [
                  { name: 'lodash', version: '4.17.20', reason: 'CVE-123' }
                ] }]
              )
            end

            it 'allows the package', :aggregate_failures do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when a risk_severity rule is exceeded' do
            before do
              create_firewall_policy(
                name: 'deny-high-volume',
                rules: [{ type: 'risk_severity', denied: [{ severity: 'high', threshold: 1 }] }]
              )

              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return(
                  [{ id: 'CVE-1', severity: 'high' }, { id: 'CVE-2', severity: 'high' }]
                )
              end
            end

            it 'names the policy, severity, count and threshold on one line', :aggregate_failures do
              expect(firewall_check).to be_error
              expect(firewall_check.message).to eq(
                "Package '#{name}' violates 'deny-high-volume' policy (risk severity rule): " \
                  "vulnerability count threshold exceeded (high: 2 of 1)"
              )
              expect(firewall_check.message).not_to include("\n")
            end
          end

          context 'when two severities are exceeded' do
            before do
              create_firewall_policy(
                name: 'strict',
                rules: [{ type: 'risk_severity',
                          denied: [{ severity: 'high', threshold: 1 }, { severity: 'critical', threshold: 0 }] }]
              )

              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return(
                  [{ id: 'CVE-1', severity: 'critical' }, { id: 'CVE-2', severity: 'high' },
                    { id: 'CVE-3', severity: 'high' }]
                )
              end
            end

            it 'names both, critical first' do
              expect(firewall_check.message).to eq(
                "Package '#{name}' violates 'strict' policy (risk severity rule): " \
                  "vulnerability count thresholds exceeded (critical: 1 of 0, high: 2 of 1)"
              )
            end
          end

          context 'when a warn-mode risk_severity rule is exceeded' do
            before do
              create_firewall_policy(
                name: 'warn-high-volume', enforcement_type: 'warn',
                rules: [{ type: 'risk_severity', denied: [{ severity: 'high', threshold: 1 }] }]
              )

              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return(
                  [{ id: 'CVE-1', severity: 'high' }, { id: 'CVE-2', severity: 'high' }]
                )
              end
            end

            it 'renders the same message on the warning payload', :aggregate_failures do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_WARNING)
              expect(firewall_check.payload[:message]).to eq(
                "Package '#{name}' violates 'warn-high-volume' policy (risk severity rule): " \
                  "vulnerability count threshold exceeded (high: 2 of 1)"
              )
            end
          end

          context 'when a license rule denies' do
            before do
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'MIT' }])
              end

              create_firewall_policy(name: 'deny-mit', rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
            end

            it 'names the license rule' do
              expect(firewall_check.message).to eq("Package 'lodash' violates 'deny-mit' policy (license rule)")
            end
          end

          context 'when naming the matched rule' do
            def rule(type)
              Security::DependencyFirewallPolicies::Rule.new({ type: type })
            end

            before do
              allow_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |ev|
                allow(ev).to receive(:evaluate).and_return([
                  { policy_name: 'deny', action: :denied, reason: :evaluation,
                    matched_rule: matched_rules.first, matched_rules: matched_rules }
                ])
              end
            end

            context 'when rules of two types match' do
              let(:matched_rules) { [rule('license'), rule('malicious')] }

              it 'names the first matched rule' do
                expect(firewall_check.message).to eq("Package 'lodash' violates 'deny' policy (license rule)")
              end
            end

            context 'when the rule type has no label' do
              let(:matched_rules) { [rule('age')] }

              it 'leaves the rule out' do
                expect(firewall_check.message).to eq("Package 'lodash' violates 'deny' policy")
              end
            end
          end

          context 'when both licenses and vulnerabilities are empty' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
            end

            it 'still evaluates the policy and lets the evaluator decide the outcome', :aggregate_failures do
              expect_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |evaluator|
                expect(evaluator).to receive(:evaluate)
                  .with(name, hash_including(licenses: [], vulnerabilities: []))
                  .and_return([])
              end

              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when the policy has only vulnerability rules and license data is empty' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }
            let(:fetched_vulnerabilities) do
              [{ id: 'CVE-2099-0001', severity: 'low' }]
            end

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return(fetched_vulnerabilities)
              end
              allow_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |ev|
                allow(ev).to receive(:evaluate)
                  .and_return([{ policy_name: 'vuln only', action: :allowed, reason: :evaluation }])
              end
            end

            it 'does not block because of the missing license data', :aggregate_failures do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when the policy has only license rules and vulnerability data is empty' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'MIT' }])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return([])
              end
              allow_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |ev|
                allow(ev).to receive(:evaluate)
                  .and_return([{ policy_name: 'license only', action: :allowed, reason: :evaluation }])
              end
            end

            it 'does not block because of the missing vulnerability data', :aggregate_failures do
              expect(firewall_check).to be_success
              expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            end
          end

          context 'when the policy has both license and vulnerability rules and neither allows' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'GPL-3.0' }])
              end
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ id: 'CVE-2099-0001', severity: 'critical' }])
              end
              allow_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |ev|
                allow(ev).to receive(:evaluate).and_return([
                  { policy_name: 'license rule', action: :denied, reason: :evaluation },
                  { policy_name: 'vulnerability rule', action: :denied, reason: :evaluation }
                ])
              end
            end

            it 'blocks the package', :aggregate_failures do
              expect(firewall_check).to be_error
              expect(firewall_check.reason).to eq(described_class::SUCCESS_BLOCKED)
            end
          end

          context 'when evaluating policy result priority' do
            let(:operation) { described_class::PACKAGE_DOWNLOAD }

            before do
              stub_feature_flags(dependency_firewall_access: true)
              allow_next_instance_of(::Security::DependencyFirewall::FetchPackageLicensesService) do |svc|
                allow(svc).to receive(:execute).and_return([{ name: 'MIT' }])
              end
              allow_next_instance_of(::Security::DependencyFirewall::PolicyEvaluator) do |ev|
                allow(ev).to receive(:evaluate).and_return(evaluator_results)
              end
            end

            context 'when results are empty' do
              let(:evaluator_results) { [] }

              it 'returns allowed' do
                expect(firewall_check).to be_success
                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
              end

              # nothing_evaluated? is vacuously true for an empty set, so this input takes the
              # same silent path as :no_policies and :no_rules. Asserted here because a guard
              # that grew a `results.present? &&` clause would flip it back to being recorded
              # while the status assertion above stayed green.
              it 'writes no audit event, internal event, or activity stat', :aggregate_failures do
                expect(Security::DependencyFirewall::CreateAuditEventsService).not_to receive(:new)
                expect(Security::DependencyFirewall::CreateEventService).not_to receive(:new)

                expect do
                  firewall_check
                  flush_activity_stats
                end.not_to change { Security::DependencyFirewallActivityStat.sum(:count) }
              end
            end

            # An allow reached without any rule running is not a firewall decision, so it must not be
            # audited, counted on the dashboard, or reported to the outcome metric.
            %i[no_policies no_rules].each do |non_evaluation_reason|
              context "when the only result is :#{non_evaluation_reason}" do
                let(:evaluator_results) { [{ action: :allowed, reason: non_evaluation_reason }] }

                it 'returns allowed', :aggregate_failures do
                  expect(firewall_check).to be_success
                  expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
                end

                it 'writes no audit event, internal event, or activity stat', :aggregate_failures do
                  expect(Security::DependencyFirewall::CreateAuditEventsService).not_to receive(:new)
                  expect(Security::DependencyFirewall::CreateEventService).not_to receive(:new)

                  expect do
                    firewall_check
                    flush_activity_stats
                  end.not_to change { Security::DependencyFirewallActivityStat.sum(:count) }
                end
              end
            end

            context 'when one policy has no rule and another allows on evaluation' do
              let(:evaluator_results) do
                [
                  { policy_name: 'policy 1', action: :allowed, reason: :no_rules },
                  { policy_name: 'policy 2', action: :allowed, reason: :evaluation }
                ]
              end

              it 'records the allow, because a rule did run' do
                expect(Security::DependencyFirewall::CreateEventService).to receive(:new).and_call_original

                firewall_check
              end
            end

            context 'when all results are :allowed' do
              let(:evaluator_results) do
                [
                  { policy_name: 'policy 1', action: :allowed, reason: :evaluation },
                  { policy_name: 'policy 2', action: :allowed, reason: :user_bypassed }
                ]
              end

              it 'returns allowed' do
                expect(firewall_check).to be_success
                expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
              end

              it 'audits the bypass/exception result rather than an empty one' do
                audit_service = instance_double(Security::DependencyFirewall::CreateAuditEventsService, execute: nil)

                expect(Security::DependencyFirewall::CreateAuditEventsService).to receive(:new).with(
                  hash_including(
                    event_type: :allowed,
                    result: { policy_name: 'policy 2', action: :allowed, reason: :user_bypassed }
                  )
                ).and_return(audit_service)

                firewall_check
              end
            end

            context 'when all allowed results have a non-notable reason' do
              let(:evaluator_results) do
                [
                  { policy_name: 'policy 1', action: :allowed, reason: :evaluation },
                  { policy_name: 'policy 2', action: :allowed, reason: :no_matches }
                ]
              end

              it 'audits with an empty result' do
                audit_service = instance_double(Security::DependencyFirewall::CreateAuditEventsService, execute: nil)

                expect(Security::DependencyFirewall::CreateAuditEventsService).to receive(:new).with(
                  hash_including(event_type: :allowed, result: {})
                ).and_return(audit_service)

                firewall_check
              end
            end

            context 'when results include :allowed, :warned, and :denied' do
              let(:evaluator_results) do
                [
                  { policy_name: 'policy 1', action: :allowed, reason: :evaluation },
                  { policy_name: 'policy 2', action: :warned, reason: :user_bypassed },
                  { policy_name: 'policy 3', action: :denied, reason: :token_bypassed }
                ]
              end

              it 'returns blocked (denied takes highest priority)' do
                expect(firewall_check).to be_error
                expect(firewall_check.reason).to eq(described_class::SUCCESS_BLOCKED)
                expect(firewall_check.message).to eq("Package 'lodash' violates 'policy 3' policy")
              end
            end

            context 'when multiple results are of the same action, the first policy name is used' do
              context 'with multiple :denied results' do
                let(:evaluator_results) do
                  [
                    { policy_name: 'block policy 1', action: :denied, reason: :evaluation },
                    { policy_name: 'block policy 2', action: :denied, reason: :evaluation }
                  ]
                end

                it 'uses the first denied policy name in the message' do
                  expect(firewall_check).to be_error
                  expect(firewall_check.message).to eq("Package 'lodash' violates 'block policy 1' policy")
                end
              end

              context 'with :allowed and :warned results' do
                let(:evaluator_results) do
                  [
                    { policy_name: 'warn policy 1', action: :allowed, reason: :evaluation },
                    { policy_name: 'warn policy 2', action: :warned, reason: :evaluation }
                  ]
                end

                it 'uses the first warned policy name in the message' do
                  expect(firewall_check).to be_success
                  expect(firewall_check.payload[:status]).to eq(described_class::SUCCESS_WARNING)
                  expect(firewall_check.payload[:message]).to eq("Package 'lodash' violates 'warn policy 2' policy")
                end
              end
            end
          end
        end

        context 'with the package metadata cache', :clean_gitlab_redis_cache do
          let_it_be(:group) do
            create(:group).tap { |group| group.namespace_settings.update!(dependency_firewall_enabled: true) }
          end

          let_it_be(:other_group) do
            create(:group).tap { |group| group.namespace_settings.update!(dependency_firewall_enabled: true) }
          end

          let_it_be(:group_project) { create(:project, group: group) }
          let_it_be(:subgroup_project) { create(:project, group: create(:group, parent: group)) }
          let_it_be(:other_group_project) { create(:project, group: other_group) }

          def check(project: self.project, user: current_user)
            described_class.firewall_check(project: project, pkg_type: pkg_type, name: name, version: version,
              operation: operation, current_user: user)
          end

          def expect_fetches(times)
            expect(Security::DependencyFirewall::FetchPackageLicensesService).to receive(:new)
              .exactly(times).times.and_call_original
            expect(Security::DependencyFirewall::FetchPackageVulnerabilitiesService).to receive(:new)
              .exactly(times).times.and_call_original
            expect(Security::DependencyFirewall::FetchPackageMaliciousService).to receive(:new)
              .exactly(times).times.and_call_original
          end

          before do
            allow(Security::DependencyFirewall::VerdictCache).to receive(:new)
              .and_return(instance_double(Security::DependencyFirewall::VerdictCache, read: nil, write: nil))
            [group_project, subgroup_project, other_group_project].each do |firewall_project|
              allow(firewall_project).to receive(:licensed_feature_available?)
                .with(:dependency_firewall).and_return(true)
            end
          end

          it 'looks a package up once for different users and projects under one top-level group',
            :aggregate_failures do
            expect_fetches(1)

            expect(check(project: group_project, user: create(:user)).payload[:pmdb_cache]).to eq('miss')
            expect(check(project: subgroup_project, user: create(:user)).payload[:pmdb_cache]).to eq('hit')
          end

          it 'looks a package up again for a project in another top-level group', :aggregate_failures do
            expect_fetches(2)

            expect(check(project: group_project).payload[:pmdb_cache]).to eq('miss')
            expect(check(project: other_group_project).payload[:pmdb_cache]).to eq('miss')
          end

          it 'reports the cache status', :aggregate_failures do
            expect(check.payload[:pmdb_cache]).to eq('miss')
            expect(check.payload[:pmdb_cache]).to eq('hit')
          end

          it 'still checks the package when Redis is unavailable', :aggregate_failures do
            allow(Gitlab::Redis::Cache).to receive(:with).and_raise(Redis::CannotConnectError)
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(instance_of(Redis::CannotConnectError), purl_type: pkg_type).twice

            result = check

            expect(result).to be_success
            expect(result.payload[:status]).to eq(described_class::SUCCESS_ALLOWED)
            expect(result.payload[:pmdb_cache]).to eq('miss')
          end

          it 'does not cache metadata when a lookup fails', :aggregate_failures do
            allow_next_instance_of(Security::DependencyFirewall::FetchPackageVulnerabilitiesService) do |service|
              allow(service).to receive(:execute).and_raise(ActiveRecord::QueryCanceled)
            end

            expect { check }.to raise_error(ActiveRecord::QueryCanceled)

            expect_fetches(1)

            check
          end

          context 'when a license rule blocks the package' do
            before do
              allow_next_instance_of(Security::DependencyFirewall::FetchPackageLicensesService) do |service|
                allow(service).to receive(:execute).and_return([{ name: 'MIT' }])
              end
              create_firewall_policy(name: 'license-policy', rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
            end

            it 'gives the same verdict from cached metadata', :aggregate_failures do
              first = check
              cached = check

              expect(cached).to be_error
              expect(cached.reason).to eq(described_class::SUCCESS_BLOCKED)
              expect(cached.message).to be_present.and eq(first.message)
              expect(cached.payload[:pmdb_cache]).to eq('hit')
            end

            it 'passes the cache status to the analytics event' do
              check
              expect(Security::DependencyFirewall::CreateEventService).to receive(:new).with(
                project, current_user, hash_including(pmdb_cache: 'hit', cache_hit: false)
              ).and_return(instance_double(Security::DependencyFirewall::CreateEventService, execute: nil))

              check
            end

            it 'still audits every check' do
              expect(Security::DependencyFirewall::CreateAuditEventsService).to receive(:new).twice
                .and_return(instance_double(Security::DependencyFirewall::CreateAuditEventsService, execute: nil))

              2.times { check }
            end
          end

          context 'when the flag is disabled' do
            before do
              stub_feature_flags(dependency_firewall_package_metadata_cache: false)
            end

            it 'does not use Redis', :aggregate_failures do
              expect(Security::DependencyFirewall::PackageMetadataCache).not_to receive(:new)
              expect_fetches(2)

              2.times { expect(check.payload).not_to have_key(:pmdb_cache) }
            end
          end

          context 'when the flag is enabled only for the root namespace' do
            before do
              stub_feature_flags(dependency_firewall_package_metadata_cache: project.root_ancestor)
            end

            it 'uses the cache' do
              expect(check.payload[:pmdb_cache]).to eq('miss')
            end

            it 'checks the flag once for both caches' do
              allow(Feature).to receive(:enabled?).and_call_original
              expect(Feature).to receive(:enabled?)
                .with(:dependency_firewall_package_metadata_cache, project.root_ancestor).once.and_call_original

              check
            end
          end

          context 'when the flag is enabled only for another namespace' do
            before do
              stub_feature_flags(
                dependency_firewall_package_metadata_cache: build_stubbed(:group, id: non_existing_record_id)
              )
            end

            it 'does not use the cache' do
              expect(check.payload).not_to have_key(:pmdb_cache)
            end
          end
        end

        context 'with the verdict cache', :clean_gitlab_redis_cache do
          let_it_be(:other_user) { create(:user) }

          let(:evaluator_results) { plain_allow_results }
          let(:evaluations) { [] }
          let(:audit_contexts) { [] }

          def check(user: current_user, project: self.project)
            described_class.firewall_check(project: project, pkg_type: pkg_type, name: name, version: version,
              operation: operation, current_user: user)
          end

          def verdict_keys
            Gitlab::Redis::Cache.with { |redis| redis.scan_each(match: 'dependency_firewall:verdicts:*').to_a }
          end

          def pttl(key)
            Gitlab::Redis::Cache.with { |redis| redis.pttl(key) }
          end

          before do
            allow_next_instances_of(Security::DependencyFirewall::PolicyEvaluator, nil) do |evaluator|
              allow(evaluator).to receive(:evaluate) do
                evaluations << evaluator
                evaluator_results
              end
            end
            allow_next_instances_of(Security::DependencyFirewall::CreateAuditEventsService, nil) do |service|
              allow(service).to receive(:execute).and_call_original
            end
            allow(::Gitlab::Audit::Auditor).to receive(:audit) { |context| audit_contexts << context }
          end

          it 'evaluates a package once for every user of the project', :aggregate_failures do
            expect(check(user: create(:user, reporter_of: project))).to be_success
            expect(check(user: create(:user, reporter_of: project))).to be_success

            expect(evaluations.size).to eq(1)
          end

          it 'evaluates the package again for another project' do
            other_project = create(:project, namespace: project.namespace)
            allow(other_project).to receive(:licensed_feature_available?).with(:dependency_firewall).and_return(true)

            check
            check(project: other_project)

            expect(evaluations.size).to eq(2)
          end

          it 'records the analytics event as a cache hit', :aggregate_failures do
            expect(Security::DependencyFirewall::CreateEventService).to receive(:new)
              .with(project, current_user, hash_including(cache_hit: false)).once.and_call_original
            expect(Security::DependencyFirewall::CreateEventService).to receive(:new)
              .with(project, current_user, hash_including(cache_hit: true)).once.and_call_original

            2.times { check }
          end

          it 'records an audit event for the cached verdict as the current user and session', :aggregate_failures do
            check
            described_class.firewall_check(project: project, pkg_type: pkg_type, name: name, version: version,
              operation: operation, current_user: other_user, session_id: 'run-abc-123')

            first, cached = audit_contexts
            expect(audit_contexts.size).to eq(2)
            expect(cached).to include(name: first[:name], author: other_user,
              message: "#{first[:message]} (from cache)")
            expect(cached[:additional_details].except(:session_id)).to eq(first[:additional_details])
            expect(cached[:additional_details]).to include(session_id: 'run-abc-123')
          end

          it 'does not cache a verdict whose audit event was not recorded', :aggregate_failures do
            allow(::Gitlab::Audit::Auditor).to receive(:audit).and_raise(StandardError)

            2.times { check }

            expect(::Gitlab::Audit::Auditor).to have_received(:audit).twice
            expect(evaluations.size).to eq(2)
            expect(verdict_keys).to be_empty
          end

          it 'counts the activity of the cached verdict' do
            check
            flush_activity_stats

            expect { check.then { flush_activity_stats } }
              .to change { Security::DependencyFirewallActivityStat.where(project_id: project.id).sum(:count) }.by(1)
          end

          context 'when the package is blocked' do
            let(:evaluator_results) do
              [{
                policy_name: 'Block Policy', action: :denied, reason: :evaluation,
                matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'malicious' })
              }]
            end

            it 'returns the same verdict from the cache', :aggregate_failures do
              first = check

              expect(Security::DependencyFirewall::CreateEventService).to receive(:new)
                .with(project, current_user, hash_including(rule_type: 'malicious', cache_hit: true))
                .and_call_original
              expect(Security::DependencyFirewallPreventedPackage.write_buffer).not_to receive(:add)

              cached = check

              expect(cached).to be_error
              expect(cached.reason).to eq(described_class::SUCCESS_BLOCKED)
              expect(cached.message).to be_present.and eq(first.message)
              expect(evaluations.size).to eq(1)
            end

            it 'records the blocked audit event again, marked as from the cache', :aggregate_failures do
              2.times { check }

              expect(audit_contexts.pluck(:name)).to eq(%w[dependency_firewall_blocked dependency_firewall_blocked])
              expect(audit_contexts.pluck(:additional_details).pluck(:matched_rule))
                .to match_array([{ type: 'malicious' }, { type: 'malicious' }])
              expect(audit_contexts.pluck(:message)).to eq([
                "Blocked package download for dependency pkg:npm/lodash@4.17.21 due to Block Policy violation",
                "Blocked package download for dependency pkg:npm/lodash@4.17.21 due to Block Policy violation " \
                  "(from cache)"
              ])
            end
          end

          context 'when the package is warned' do
            let(:evaluator_results) do
              [{
                policy_name: 'Warn Policy', action: :warned, reason: :evaluation,
                matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'package_version' })
              }]
            end

            it 'returns the same verdict from the cache', :aggregate_failures do
              first = check

              expect(Security::DependencyFirewall::CreateEventService).to receive(:new)
                .with(project, current_user, hash_including(rule_type: 'package_version', cache_hit: true))
                .and_call_original

              expect(check.payload).to eq(first.payload.except(:pmdb_cache))
              expect(first.payload[:message]).to be_present
            end

            it 'records the warned audit event again, marked as from the cache', :aggregate_failures do
              2.times { check }

              expect(audit_contexts.pluck(:name)).to eq(%w[dependency_firewall_warned dependency_firewall_warned])
              expect(audit_contexts.second[:message]).to eq("#{audit_contexts.first[:message]} (from cache)")
            end
          end

          context 'when no rule was evaluated' do
            let(:evaluator_results) { [] }

            it 'records nothing for the cached verdict either', :aggregate_failures do
              check

              expect(Security::DependencyFirewall::CreateEventService).not_to receive(:new)
              expect(Security::DependencyFirewallActivityStat).not_to receive(:increment!)
              expect(::Gitlab::ErrorTracking).not_to receive(:track_exception)
              expect(check.payload).to eq(status: described_class::SUCCESS_ALLOWED)
              expect(audit_contexts).to be_empty
              expect(evaluations.size).to eq(1)
            end
          end

          context "when a cache hit's matched rule records dashboard activity" do
            let_it_be(:rule) { create(:dependency_firewall_policy_rule) }

            where(:action, :outcome) do
              [
                [:denied, 'blocked'],
                [:warned, 'warned']
              ]
            end

            with_them do
              let(:evaluator_results) do
                [{
                  policy_name: 'Block Policy', action: action, reason: :evaluation,
                  matched_rule: Security::DependencyFirewallPolicies::Rule.new(type: 'malicious', rule_id: rule.id)
                }]
              end

              it 'counts the cached verdict against the rule and outcome', :aggregate_failures do
                check
                flush_activity_stats

                expect { check.then { flush_activity_stats } }.to change {
                  Security::DependencyFirewallActivityStat
                    .where(dependency_firewall_policy_rule_id: rule.id, project_id: project.id, outcome: outcome)
                    .sum(:count)
                }.by(1)
                expect(evaluations.size).to eq(1)
              end
            end
          end

          context 'when the firewall is turned off after a verdict is cached' do
            let(:evaluator_results) do
              [{
                policy_name: 'Block Policy', action: :denied, reason: :evaluation,
                matched_rule: Security::DependencyFirewallPolicies::Rule.by_type({ type: 'malicious' })
              }]
            end

            it 'allows the package without reading the cache', :aggregate_failures do
              expect(check).to be_error

              project.root_ancestor.namespace_settings.update!(dependency_firewall_enabled: false)
              expect(Security::DependencyFirewall::VerdictCache).not_to receive(:new)

              expect(check.payload).to eq(status: described_class::SUCCESS_ALLOWED)
              expect(evaluations.size).to eq(1)
            end
          end

          context 'when the flag is enabled only for the root namespace' do
            before do
              stub_feature_flags(dependency_firewall_package_metadata_cache: project.root_ancestor)
            end

            it 'reuses the verdict' do
              2.times { check }

              expect(evaluations.size).to eq(1)
            end
          end

          context 'when the flag is enabled only for another namespace' do
            before do
              stub_feature_flags(
                dependency_firewall_package_metadata_cache: build_stubbed(:group, id: non_existing_record_id)
              )
            end

            it 'evaluates every check' do
              2.times { check }

              expect(evaluations.size).to eq(2)
            end
          end

          context 'when the user bypasses a policy' do
            before do
              create_firewall_policy(name: 'Bypass Policy', rules: [{ type: 'license', denied: [{ name: 'MIT' }] }],
                bypass_settings: { users: [{ id: current_user.id }], access_tokens: [] })
            end

            it 'neither reads nor writes the cache', :aggregate_failures do
              expect(Security::DependencyFirewall::VerdictCache).not_to receive(:new)

              2.times { check }

              expect(evaluations.size).to eq(2)
            end

            it 'still shares verdicts between users who do not bypass it' do
              check
              2.times { check(user: other_user) }

              expect(evaluations.size).to eq(2)
            end
          end

          it 'evaluates again after package version rules are toggled' do
            stub_feature_flags(dependency_firewall_package_version: false)
            check
            stub_feature_flags(dependency_firewall_package_version: true)
            check

            expect(evaluations.size).to eq(2)
          end

          it 'evaluates again after age rules are toggled' do
            stub_feature_flags(dependency_firewall_age_rule: false)
            check
            stub_feature_flags(dependency_firewall_age_rule: true)
            check

            expect(evaluations.size).to eq(2)
          end

          it 'evaluates again after the policies change' do
            check
            create_firewall_policy(name: 'New Policy', rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
            check

            expect(evaluations.size).to eq(2)
          end

          context 'when Redis is unavailable' do
            before do
              allow(Gitlab::Redis::Cache).to receive(:with).and_raise(Redis::CannotConnectError)
            end

            it 'evaluates the package', :aggregate_failures do
              expect(check.payload).to include(status: described_class::SUCCESS_ALLOWED)
              expect(evaluations.size).to eq(1)
            end
          end

          context 'when the feature flag is disabled' do
            before do
              stub_feature_flags(dependency_firewall_package_metadata_cache: false)
            end

            it 'evaluates every check', :aggregate_failures do
              2.times { check }

              expect(evaluations.size).to eq(2)
              expect(verdict_keys).to be_empty
            end
          end

          describe 'expiry' do
            def metadata_key
              Gitlab::Redis::Cache.with do |redis|
                redis.scan_each(match: 'dependency_firewall:package_metadata:*').first
              end
            end

            it 'keeps a verdict from freshly fetched metadata for the full TTL' do
              check

              expect(pttl(verdict_keys.first))
                .to be_within(5_000).of(Security::DependencyFirewall::VerdictCache::TTL.in_milliseconds)
            end

            it 'expires a verdict no later than the cached metadata it came from' do
              check
              Gitlab::Redis::Cache.with do |redis|
                redis.del(verdict_keys.first)
                redis.pexpire(metadata_key, 30_000)
              end

              check

              expect(pttl(verdict_keys.first)).to be_between(25_000, 30_000)
            end

            it 'expires a verdict no later than freshly fetched metadata', :freeze_time do
              allow_next_instances_of(Security::DependencyFirewall::PolicyEvaluator, nil) do |evaluator|
                allow(evaluator).to receive(:evaluate) do
                  travel(2.minutes)
                  evaluator_results
                end
              end

              check

              expect(pttl(verdict_keys.first)).to be_between(1, 3.minutes.in_milliseconds)
            end

            it 'does not cache a verdict when the cached metadata has no expiry left' do
              check
              Gitlab::Redis::Cache.with do |redis|
                redis.del(verdict_keys.first)
                redis.persist(metadata_key)
              end

              check

              expect(verdict_keys).to be_empty
            end
          end
        end

        context 'when a cached verdict is replayed', :clean_gitlab_redis_cache do
          before do
            allow_next_instances_of(Security::DependencyFirewall::CreateAuditEventsService, nil) do |service|
              allow(service).to receive(:execute).and_call_original
            end
            allow(::Gitlab::Audit::Auditor).to receive(:audit)
            create_firewall_policy(name: 'Block Policy', rules: [{ type: 'license', denied: [{ name: 'MIT' }] }])
            allow_next_instances_of(Security::DependencyFirewall::FetchPackageLicensesService, nil) do |service|
              allow(service).to receive(:execute).and_return([{ name: 'MIT' }])
            end
          end

          it 'neither loads nor evaluates the policy rules', :aggregate_failures do
            other_user = create(:user)
            expect(firewall_check).to be_error

            expect_next_instance_of(Security::DependencyFirewall::PolicyEvaluator) do |evaluator|
              expect(evaluator).not_to receive(:evaluate)
            end

            recorder = ActiveRecord::QueryRecorder.new do
              result = described_class.firewall_check(project: project, pkg_type: pkg_type, name: name,
                version: version, operation: operation, current_user: other_user)

              expect(result).to be_error
            end

            expect(recorder.log).to all(exclude('dependency_firewall_policy_rules'))
          end
        end
      end
    end
  end
end
