# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DailyFlowOnPushWorker, feature_category: :duo_agent_platform do
  include ExclusiveLeaseHelpers

  subject(:worker) { described_class.new }

  describe '#perform' do
    let_it_be(:group) { create(:group) }
    let_it_be_with_reload(:project) { create(:project, group: group) }
    let_it_be(:pusher) { create(:user) }

    let(:project_id) { project.id }
    let(:pusher_id) { pusher.id }
    let(:lease_key) { "sdlc_context_agent:#{project.id}" }
    let(:lease) { stub_exclusive_lease(lease_key, timeout: 24.hours) }

    subject(:perform) { worker.perform(project_id, pusher_id) }

    before do
      create(:ai_catalog_enabled_foundational_flow, :for_namespace, namespace: group)
      allow(lease).to receive(:exists?).and_return(false)
    end

    context 'when project does not exist' do
      let(:project_id) { non_existing_record_id }

      it 'returns early without enqueuing anything' do
        expect(::Gitlab::ExclusiveLease).not_to receive(:new)

        perform
      end
    end

    context 'when pusher does not exist' do
      let(:pusher_id) { non_existing_record_id }

      it 'returns early without enqueuing anything' do
        expect(::Gitlab::ExclusiveLease).not_to receive(:new)

        perform
      end
    end

    context 'when the pusher is not a human user' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        allow(User).to receive(:find_by_id).with(pusher_id).and_return(pusher)
        allow(pusher).to receive(:human?).and_return(false)
      end

      it 'returns early without acquiring a lease' do
        expect(::Gitlab::ExclusiveLease).not_to receive(:new)

        perform
      end
    end

    context 'when the feature flag is disabled' do
      before do
        stub_feature_flags(sdlc_context_agent_trigger: false)
      end

      it 'returns early without acquiring a lease' do
        expect(::Gitlab::ExclusiveLease).not_to receive(:new)

        perform
      end
    end

    context 'when duo_vulnerability_context_analysis_enabled is false' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: false)
      end

      it 'does not trigger the flow' do
        expect(Ai::FlowTriggers::RunService).not_to receive(:new)
        worker.perform(project.id, pusher.id)
      end

      context 'when a triage and remediation profile runs vulnerability context automatically' do
        before do
          stub_licensed_features(security_scan_profiles: true)

          profile = create(:security_scan_profile, :triage_and_remediation, namespace: group)
          create(:security_scan_profile_trigger,
            scan_profile: profile, trigger_type: :vulnerability_enrichment,
            configuration_values: { run_mode: 'auto', severity_level: 'high' })
          create(:security_scan_profile_project, scan_profile: profile, project: project)
        end

        context 'when the project has an active vulnerability at the severity floor' do
          before do
            create(:vulnerability, :with_finding, :high, :detected, project: project)
          end

          it 'acquires the lease' do
            expect(lease).to receive(:try_obtain)

            perform
          end
        end

        context 'when the project has no active vulnerability at the severity floor' do
          before do
            create(:vulnerability, :with_finding, :medium, :detected, project: project)
          end

          it 'returns early without acquiring a lease' do
            expect(lease).not_to receive(:try_obtain)

            perform
          end
        end

        context 'when the vulnerability_context_profile_trigger feature flag is disabled' do
          before do
            stub_feature_flags(vulnerability_context_profile_trigger: false)
            create(:vulnerability, :with_finding, :high, :detected, project: project)
          end

          it 'returns early without acquiring a lease' do
            expect(::Gitlab::ExclusiveLease).not_to receive(:new)

            perform
          end
        end
      end
    end

    context 'when no EnabledFoundationalFlow exists for the project ancestor namespaces' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        ::Ai::Catalog::EnabledFoundationalFlow.delete_all
      end

      it 'returns early without acquiring a lease' do
        expect(::Gitlab::ExclusiveLease).not_to receive(:new)

        perform
      end
    end

    context 'when the exclusive lease is already held (debounce)' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        stub_exclusive_lease_taken(lease_key, timeout: 24.hours)
      end

      it 'returns early without dispatching the flow' do
        expect { perform }.not_to raise_error
      end

      it 'does not check the severity floor' do
        expect(::Vulnerabilities::AiTriage::Eligibility).not_to receive(:vulnerability_context_severity_allowed?)

        perform
      end
    end

    context 'when the exclusive lease cannot be obtained' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        allow(lease).to receive(:try_obtain).and_return(false)
      end

      it 'returns early without dispatching the flow' do
        expect(Ai::Catalog::ItemConsumer).not_to receive(:find_by_project_and_flow_reference)
        expect(Ai::FlowTriggers::RunService).not_to receive(:new)

        perform
      end
    end

    context 'when the lease is acquired and a consumer exists' do
      let_it_be(:vuln_context_item) do
        create(:ai_catalog_item, :flow,
          foundational_flow_reference: 'business_context_security_guidelines/experimental',
          visibility: :public)
      end

      let_it_be(:consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: vuln_context_item)
      end

      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }

      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute)
      end

      it 'instantiates RunService with the correct arguments' do
        perform

        expect(Ai::FlowTriggers::RunService).to have_received(:new).with(
          project: project,
          current_user: pusher,
          flow_trigger: an_instance_of(Ai::FlowTrigger),
          resource: nil
        )
      end

      it 'calls execute with input and event' do
        perform

        expect(run_service).to have_received(:execute).with(input: '', event: :commit_to_default_branch)
      end

      context 'when the consumer has no active service account' do
        before do
          allow_next_instance_of(Ai::FlowTrigger) do |trigger|
            allow(trigger).to receive(:service_account).and_return(nil)
          end
        end

        it 'logs a warning and does not call RunService' do
          expect(Ai::FlowTriggers::RunService).not_to receive(:new)
          expect(Sidekiq.logger).to receive(:warn).with(
            hash_including(
              'message' => 'Item consumer has no active service account, skipping.',
              'project_id' => project.id
            )
          )

          perform
        end
      end
    end

    context 'when the lease is acquired but no consumer exists' do
      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
      end

      it 'logs a warning and does not call RunService' do
        expect(Ai::FlowTriggers::RunService).not_to receive(:new)
        expect(Sidekiq.logger).to receive(:warn).with(
          hash_including(
            'message' => 'No item consumer found for project, skipping.',
            'project_id' => project.id
          )
        )

        perform
      end
    end

    context 'when multiple consumers exist for the project' do
      let_it_be(:sast_item) do
        create(:ai_catalog_item, :flow, foundational_flow_reference: 'sast_fp_detection/v1', visibility: :public)
      end

      let_it_be(:vuln_context_item) do
        create(:ai_catalog_item, :flow,
          foundational_flow_reference: 'business_context_security_guidelines/experimental', visibility: :public)
      end

      let_it_be(:sast_consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: sast_item)
      end

      let_it_be(:vuln_context_consumer) do
        create(:ai_catalog_item_consumer, :child_item_consumer, project: project, item: vuln_context_item)
      end

      let(:run_service) { instance_double(Ai::FlowTriggers::RunService) }

      before do
        project.project_setting.update!(duo_vulnerability_context_analysis_enabled: true)
        allow(Ai::FlowTriggers::RunService).to receive(:new).and_return(run_service)
        allow(run_service).to receive(:execute)
      end

      it 'selects the vulnerability context analysis consumer' do
        perform

        expect(Ai::FlowTriggers::RunService).to have_received(:new).with(
          project: project,
          current_user: pusher,
          flow_trigger: having_attributes(
            ai_catalog_item_consumer: vuln_context_consumer
          ),
          resource: nil
        )
      end
    end
  end
end
