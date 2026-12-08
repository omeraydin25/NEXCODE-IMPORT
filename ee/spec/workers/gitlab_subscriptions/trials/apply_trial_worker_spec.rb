# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::Trials::ApplyTrialWorker, feature_category: :plan_provisioning do
  describe '#perform' do
    let(:logger) { described_class.new.send(:logger) }
    let(:user) { build(:user, id: non_existing_record_id) }
    let(:job_args) { [user.id, trial_user_information] }

    it 'has high urgency' do
      expect(described_class.get_urgency).to eq(:high)
    end

    context 'when valid to generate a trial' do
      let_it_be(:namespace) { create(:namespace) }

      let(:trial_user_information) do
        {
          'namespace_id' => namespace.id,
          'namespace' => namespace.slice(:id, :name, :path, :kind, :trial_ends_on).stringify_keys
        }
      end

      context 'when trial is successfully applied' do
        let(:service) { instance_double(GitlabSubscriptions::Trials::ApplyTrialService) }

        before do
          trial_params = { uid: user.id, trial_user_information: trial_user_information.deep_symbolize_keys }
          allow(GitlabSubscriptions::Trials::ApplyTrialService).to receive(:new).with(trial_params).and_return(service)
          allow(service).to receive(:execute).and_return(ServiceResponse.success)
        end

        include_examples 'an idempotent worker' do
          it 'executes apply trial and is successful' do
            expect(service).to receive(:execute).and_return(ServiceResponse.success)
            expect(logger).not_to receive(:error)

            described_class.new.perform(*job_args)
          end
        end

        it 'does not enrol a personal namespace in the first-steps checklist experiment', :experiment, :saas do
          stub_experiments(trial_first_steps_checklist: :candidate)

          described_class.new.perform(*job_args)

          expect_no_snowplow_event(
            category: 'trial_first_steps_checklist', action: :assignment, namespace: anything, context: anything
          )
        end
      end

      context 'when not successful in generating a trial' do
        let(:service) do
          instance_double(GitlabSubscriptions::Trials::ApplyTrialService, valid_to_generate_trial?: true)
        end

        let(:result) do
          ServiceResponse.error(
            message: '_some_error_', payload: { cdot_status: status, cdot_unavailable: unavailable }
          )
        end

        let(:status) { 422 }
        let(:unavailable) { false }

        let(:log_params) do
          {
            class: described_class.name,
            message: result.errors,
            Labkit::Fields::GL_USER_ID => user.id,
            Labkit::Fields::GL_NAMESPACE_ID => namespace.id,
            cdot_status: status,
            cdot_unavailable: unavailable
          }
        end

        before do
          allow(GitlabSubscriptions::Trials::ApplyTrialService)
            .to receive(:new)
                  .with(uid: user.id, trial_user_information: trial_user_information.deep_symbolize_keys)
                  .and_return(service)
          allow(service).to receive(:execute).and_return(result)
        end

        context 'when CustomersDot rejected the request' do
          it 'logs the error without the request params and does not retry' do
            expect(logger).to receive(:error)
              .with(a_hash_including(log_params.stringify_keys).and(exclude('params'))).and_call_original

            expect { described_class.new.perform(*job_args) }.not_to raise_error
          end
        end

        context 'when the trial request never reached CustomersDot' do
          let(:result) { ServiceResponse.error(message: '_some_error_') }

          it 'raises so the job is retried' do
            expect { described_class.new.perform(*job_args) }.to raise_error(described_class::ApplyTrialError)
          end
        end

        context 'when CustomersDot is unavailable' do
          let(:status) { 503 }
          let(:unavailable) { true }

          it 'logs the error and raises so the job is retried' do
            expect(logger).to receive(:error).with(hash_including(log_params.stringify_keys)).and_call_original

            expect { described_class.new.perform(*job_args) }.to raise_error(described_class::ApplyTrialError)
          end
        end

        context 'when the failure is not a CustomersDot rejection' do
          using RSpec::Parameterized::TableSyntax

          where(:status) { [408, 429, 520, 524] }

          with_them do
            it 'raises so the job is retried' do
              expect { described_class.new.perform(*job_args) }.to raise_error(described_class::ApplyTrialError)
            end
          end
        end
      end
    end

    context 'with the trial_first_steps_checklist experiment', :experiment, :saas do
      let_it_be(:group) { create(:group) }

      let(:worker) { described_class.new }
      let(:service) { instance_double(GitlabSubscriptions::Trials::ApplyTrialService, valid_to_generate_trial?: true) }
      let(:result) { ServiceResponse.success }
      let(:trial_user_information) { { 'namespace_id' => group.id } }

      def expect_no_assignment_event
        # Without the kwargs this never matches, because GLEX always passes namespace and context.
        expect_no_snowplow_event(
          category: 'trial_first_steps_checklist', action: :assignment, namespace: anything, context: anything
        )
      end

      before do
        allow(GitlabSubscriptions::Trials::ApplyTrialService)
          .to receive(:new)
                .with(uid: user.id, trial_user_information: trial_user_information.deep_symbolize_keys)
                .and_return(service)
        allow(service).to receive(:execute).and_return(result)
      end

      context 'when the trial is applied' do
        where(:variant) { %i[candidate control] }

        with_them do
          before do
            stub_experiments(trial_first_steps_checklist: variant)
          end

          it 'enrols the group' do
            worker.perform(*job_args)

            expect_snowplow_event(
              category: 'trial_first_steps_checklist',
              action: :assignment,
              namespace: group,
              context: [{
                schema: 'iglu:com.gitlab/gitlab_experiment/jsonschema/1-0-3',
                data: a_hash_including(experiment: 'trial_first_steps_checklist', variant: variant.to_s)
              }]
            )
          end
        end
      end

      context 'when the trial is not applied' do
        let(:result) { ServiceResponse.error(message: '_some_error_') }

        before do
          stub_experiments(trial_first_steps_checklist: :candidate)
        end

        it 'does not enrol the group' do
          expect { worker.perform(*job_args) }.to raise_error(described_class::ApplyTrialError)

          expect_no_assignment_event
        end
      end

      context 'when the experiment flag is off' do
        before do
          stub_feature_flags(trial_first_steps_checklist: false)
        end

        it 'does not enrol the group' do
          worker.perform(*job_args)

          expect_no_assignment_event
        end
      end

      context 'when the group is a subgroup' do
        let_it_be(:subgroup) { create(:group, parent: group) }

        let(:trial_user_information) { { 'namespace_id' => subgroup.id } }

        before do
          stub_experiments(trial_first_steps_checklist: :candidate)
        end

        it 'does not enrol the subgroup' do
          worker.perform(*job_args)

          expect_no_assignment_event
        end
      end

      context 'when the group does not exist' do
        let(:trial_user_information) { { 'namespace_id' => non_existing_record_id } }

        before do
          stub_experiments(trial_first_steps_checklist: :candidate)
        end

        it 'does not raise or enrol' do
          expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

          expect { worker.perform(*job_args) }.not_to raise_error
          expect_no_assignment_event
        end
      end

      context 'when enrolment raises' do
        let(:error) { StandardError.new('_enrolment_error_') }

        before do
          allow_next_instance_of(TrialFirstStepsChecklistExperiment) do |instance|
            allow(instance).to receive(:run).and_raise(error)
          end
        end

        it 'tracks the exception without failing the trial job' do
          expect(Gitlab::ErrorTracking).to receive(:track_exception).with(
            error,
            user_id: user.id,
            namespace_id: group.id,
            experiment: :trial_first_steps_checklist
          )

          expect { worker.perform(*job_args) }.not_to raise_error
        end
      end
    end

    context 'when a render check cached a CustomersDot failure', :saas, :use_clean_rails_memory_store_caching do
      let_it_be(:namespace) { create(:group) }

      let(:trial_user_information) do
        {
          'namespace_id' => namespace.id,
          'sync_to_gl' => true,
          'namespace' => namespace.slice(:id, :name, :path, :kind, :trial_ends_on).stringify_keys
        }
      end

      before do
        allow(Gitlab::SubscriptionPortal::Client).to receive(:namespace_eligible_trials).and_return(
          { success: false, data: { errors: 'timeout' } },
          { success: true, data: { namespaces: { namespace.id.to_s => [GitlabSubscriptions::Trials::FREE_TRIAL_TYPE_V2] } } }
        )
        allow(Gitlab::SubscriptionPortal::Client).to receive(:generate_trial)
          .and_return({ success: false, unavailable: true })

        GitlabSubscriptions::Trials.namespace_eligible?(namespace, fail_fast: true)
      end

      it 'checks eligibility again and raises so the job is retried' do
        expect { described_class.new.perform(*job_args) }.to raise_error(described_class::ApplyTrialError)
      end
    end

    context 'when not valid to generate a trial' do
      let(:log_params) do
        {
          class: described_class.name,
          message: ['Not valid to generate a trial with current information'],
          Labkit::Fields::GL_USER_ID => user.id,
          Labkit::Fields::GL_NAMESPACE_ID => trial_user_information['namespace_id']
        }
      end

      context 'without namespace_id' do
        let(:trial_user_information) { {} }

        it 'does not apply the trial and logs an error' do
          expect(logger).to receive(:error).with(hash_including(log_params.stringify_keys)).and_call_original

          expect { described_class.new.perform(*job_args) }.not_to raise_error
        end
      end

      context 'when namespace does not exist' do
        let(:trial_user_information) { { 'namespace_id' => non_existing_record_id } }

        it 'does not apply the trial and logs an error' do
          expect(logger).to receive(:error).with(hash_including(log_params.stringify_keys)).and_call_original

          expect { described_class.new.perform(*job_args) }.not_to raise_error
        end
      end
    end
  end

  describe '.sidekiq_retry_in' do
    using RSpec::Parameterized::TableSyntax

    subject(:retry_in) { described_class.sidekiq_retry_in_block.call(count, exception, {}) }

    let(:exception) { described_class::ApplyTrialError.new }

    where(:count, :expected) do
      0  | nil
      9  | nil
      10 | :kill
    end

    with_them do
      it { is_expected.to eq(expected) }
    end
  end

  describe '.sidekiq_retries_exhausted' do
    let(:job) { { 'jid' => '123', 'args' => [1, { 'namespace_id' => 2, 'company_name' => 'Acme' }] } }

    it 'logs the trial that was not applied without its params' do
      expect(Gitlab::AppLogger).to receive(:error).with(
        class: described_class.name,
        message: 'Trial not applied after retries were exhausted',
        jid: '123',
        Labkit::Fields::GL_USER_ID => 1,
        Labkit::Fields::GL_NAMESPACE_ID => 2
      )

      described_class.sidekiq_retries_exhausted_block.call(job, StandardError.new)
    end
  end

  describe '.get_concurrency_limit' do
    subject(:concurrency_limit) { described_class.get_concurrency_limit }

    it { is_expected.to eq(described_class::CONCURRENCY_LIMIT) }
  end
end
