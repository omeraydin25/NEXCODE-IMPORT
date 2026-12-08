# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewall::CreateEventService, feature_category: :dependency_firewall do
  let_it_be(:project) { create(:project) }
  let_it_be(:namespace) { project.namespace }

  let(:enforcement) { Security::DependencyFirewall::EnforcementService }
  let(:operation) { described_class::PACKAGE_DOWNLOAD }
  let(:outcome) { enforcement::SUCCESS_ALLOWED }
  let(:purl) { 'pkg:npm/lodash@4.17.21' }
  let(:cache_hit) { false }
  let(:runtime_ms) { 42 }

  let(:params) do
    {
      operation: operation,
      outcome: outcome,
      namespace: namespace,
      purl: purl,
      cache_hit: cache_hit,
      runtime_ms: runtime_ms
    }
  end

  subject(:service) { described_class.new(project, nil, params) }

  describe '#execute' do
    context 'when translating outcome to label in additional_properties' do
      where(:outcome, :rule_type, :expected_label) do
        e = Security::DependencyFirewall::EnforcementService
        [
          [e::SUCCESS_ALLOWED, nil, 'allowed'],
          [e::SUCCESS_BLOCKED, 'license', 'blocked-license'],
          [e::SUCCESS_BLOCKED, 'malicious', 'blocked-malicious'],
          [e::SUCCESS_BLOCKED, 'risk_severity', 'blocked-vulnerability'],
          [e::SUCCESS_BLOCKED, 'package_version', 'blocked-package-version'],
          [e::SUCCESS_BLOCKED, 'age', 'blocked-age'],
          [e::SUCCESS_WARNING, 'license', 'warn-license'],
          [e::SUCCESS_WARNING, 'malicious', 'warn-malicious'],
          [e::SUCCESS_WARNING, 'risk_severity', 'warn-vulnerability'],
          [e::SUCCESS_WARNING, 'package_version', 'warn-package-version'],
          [e::SUCCESS_WARNING, 'age', 'warn-age']
        ]
      end

      with_them do
        let(:params) { super().merge(rule_type: rule_type) }

        it 'sets the correct label' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: expected_label, property: "0", value: runtime_ms, purl: purl })
        end
      end
    end

    context 'when a blocked or warned outcome has no usable rule type' do
      where(:outcome, :rule_type, :expected_label) do
        e = Security::DependencyFirewall::EnforcementService
        [
          [e::SUCCESS_BLOCKED, nil, 'blocked-license'],
          [e::SUCCESS_BLOCKED, 'unmapped', 'blocked-license'],
          [e::SUCCESS_WARNING, nil, 'warn-license'],
          [e::SUCCESS_WARNING, 'unmapped', 'warn-license']
        ]
      end

      with_them do
        let(:params) { super().merge(rule_type: rule_type) }

        it 'falls back to the license label, reports it, and still tracks the event' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception)
            .with(an_instance_of(ArgumentError), project_id: project.id)

          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: expected_label, property: "0", value: runtime_ms, purl: purl })
        end
      end
    end

    context 'when operation is valid' do
      it 'tracks the correct event with all parameters' do
        expect { service.execute }
          .to trigger_internal_events(
            'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
          )
          .with(
            user: nil,
            project: project,
            namespace: namespace,
            additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl }
          )
      end

      context 'with cache hit' do
        let(:cache_hit) { true }

        it 'sets property to "1"' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "1", value: runtime_ms, purl: purl })
        end
      end

      context 'with a session_id' do
        let(:params) { super().merge(session_id: 'abc-123') }

        it 'includes session_id in additional_properties' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: {
                label: 'allowed', property: "0", value: runtime_ms, purl: purl, session_id: 'abc-123'
              })
        end
      end

      context 'without a session_id' do
        it 'omits the session_id key from additional_properties' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
        end
      end

      context 'with a pmdb_cache status on a package operation' do
        let(:params) { super().merge(pmdb_cache: 'hit') }

        where(:operation, :event_suffix) do
          [
            [described_class::PACKAGE_DOWNLOAD, 'package_download_from_package_registry'],
            [described_class::PACKAGE_UPLOAD, 'package_upload_to_package_registry'],
            [described_class::PACKAGE_FORWARDED, 'forwarded_package_download_from_package_registry']
          ]
        end

        with_them do
          it 'includes pmdb_cache in additional_properties' do
            expect { service.execute }
              .to trigger_internal_events("collect_dependency_firewall_metrics_on_#{event_suffix}")
              .with(project: project, namespace: namespace,
                additional_properties: {
                  label: 'allowed', property: "0", value: runtime_ms, purl: purl, pmdb_cache: 'hit'
                })
          end
        end
      end

      context 'with container pull operation' do
        let(:operation) { described_class::CONTAINER_PULL }
        let(:purl) { 'pkg:docker/cassandra@sha256:244fd47e07d1004f0aed9c' }

        it 'tracks the container pull event with purl in additional_properties, and no session_id' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_image_pull_from_container_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
        end
      end

      context 'with a pmdb_cache status on a container operation' do
        let(:purl) { 'pkg:docker/cassandra@sha256:244fd47e07d1004f0aed9c' }
        let(:params) { super().merge(pmdb_cache: 'hit') }

        where(:operation, :event_suffix) do
          [
            [described_class::CONTAINER_PULL, 'image_pull_from_container_registry'],
            [described_class::CONTAINER_PUSH, 'image_push_to_container_registry']
          ]
        end

        with_them do
          it 'omits pmdb_cache, which describes package metadata lookups' do
            expect { service.execute }
              .to trigger_internal_events("collect_dependency_firewall_metrics_on_#{event_suffix}")
              .with(project: project, namespace: namespace,
                additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
          end
        end
      end

      context 'with forwarded package download' do
        let(:operation) { described_class::PACKAGE_FORWARDED }

        it 'tracks the forwarded download event' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_forwarded_package_download_from_package_registry'
            )
            .with(user: nil, project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
        end
      end

      context 'with package upload operation' do
        let(:operation) { described_class::PACKAGE_UPLOAD }

        it 'tracks the package upload event' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_package_upload_to_package_registry'
            )
            .with(user: nil, project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
        end

        # The API endpoint evaluates uploads too, so upload events can carry the session id.
        # The tracking validator raises for an undeclared property in test, so this also proves
        # the upload event definition declares it.
        context 'with a session_id' do
          let(:params) { super().merge(session_id: 'abc-123') }

          it 'includes session_id in additional_properties' do
            expect { service.execute }
              .to trigger_internal_events(
                'collect_dependency_firewall_metrics_on_package_upload_to_package_registry'
              )
              .with(project: project, namespace: namespace,
                additional_properties: {
                  label: 'allowed', property: "0", value: runtime_ms, purl: purl, session_id: 'abc-123'
                })
          end
        end
      end

      context 'with container push operation' do
        let(:operation) { described_class::CONTAINER_PUSH }
        let(:purl) { 'pkg:docker/my-app@sha256:a1b2c3d4e5f6' }

        it 'tracks the container push event with purl in additional_properties' do
          expect { service.execute }
            .to trigger_internal_events(
              'collect_dependency_firewall_metrics_on_image_push_to_container_registry'
            )
            .with(project: project, namespace: namespace,
              additional_properties: { label: 'allowed', property: "0", value: runtime_ms, purl: purl })
        end
      end
    end

    context 'when current_user is a User' do
      let_it_be(:user) { create(:user) }

      subject(:service) { described_class.new(project, user, params) }

      it 'forwards the user to the internal-events tracker' do
        expect { service.execute }
          .to trigger_internal_events(
            'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
          )
          .with(
            user: user,
            project: project,
            namespace: namespace,
            additional_properties: { label: 'allowed', property: '0', value: runtime_ms, purl: purl }
          )
      end
    end

    context 'when current_user is a DeployToken' do
      # Regression for https://gitlab.com/gitlab-org/gitlab/-/work_items/606353:
      # Gitlab::Tracking::EventValidator rejects non-User values on the :user key,
      # so tracking must fall back to :user=>nil when a deploy token is the actor
      # (CI_JOB_TOKEN, deploy-token package requests, etc.).
      let_it_be(:deploy_token) { create(:deploy_token) }

      subject(:service) { described_class.new(project, deploy_token, params) }

      it 'omits the user and still tracks the event' do
        expect { service.execute }
          .to trigger_internal_events(
            'collect_dependency_firewall_metrics_on_package_download_from_package_registry'
          )
          .with(
            user: nil,
            project: project,
            namespace: namespace,
            additional_properties: { label: 'allowed', property: '0', value: runtime_ms, purl: purl }
          )
      end

      it 'does not raise InvalidPropertyTypeError' do
        expect { service.execute }.not_to raise_error
      end
    end

    context 'when operation is invalid' do
      let(:operation) { 999 }

      it 'logs a warning and does not track an event' do
        expect(Gitlab::AppLogger).to receive(:warn).with(/unknown operation/)
        expect { service.execute }.not_to trigger_internal_events
      end
    end
  end

  it 'has an event label for every rule type' do
    expect(described_class::RULE_TYPE_LABEL_SUFFIXES.keys)
      .to include(*Security::DependencyFirewallPolicyRule.types.keys)
  end

  describe '#outcome_label' do
    it 'raises on unknown outcome' do
      expect { service.send(:outcome_label, :unknown) }
        .to raise_error(ArgumentError, /unknown outcome/)
    end
  end
end
