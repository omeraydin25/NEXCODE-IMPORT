# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Onboarding::CreateIterableTriggerWorker, feature_category: :onboarding do
  describe '#perform' do
    let(:iterable_params) do
      { 'glm_source' => 'gitlab.com', 'provider' => 'gitlab', 'opt_in' => 'false', 'uid' => non_existing_record_id }
    end

    let(:service) { instance_double(::Onboarding::CreateIterableTriggerService) }
    let(:logger) { described_class.new.send(:logger) }
    let(:job_args) { [iterable_params] }

    before do
      allow_next_instance_of(::Onboarding::CreateIterableTriggerService) do |instance|
        allow(instance).to receive(:execute).with(iterable_params).and_return(result)
      end
    end

    context 'when request is successful' do
      let(:result) { ServiceResponse.success }

      include_examples 'an idempotent worker' do
        it 'executes successfully' do
          expect(logger).not_to receive(:error)

          expect { described_class.new.perform(*job_args) }.not_to raise_error
        end
      end
    end

    context 'when request is not successful' do
      let(:result) do
        ServiceResponse.error(message: '_some_error_', payload: { cdot_status: status, cdot_unavailable: unavailable })
      end

      let(:status) { 422 }
      let(:unavailable) { false }

      let(:log_params) do
        {
          class: described_class.name,
          message: result.errors,
          Labkit::Fields::GL_USER_ID => non_existing_record_id,
          cdot_status: status,
          cdot_unavailable: unavailable
        }
      end

      context 'when CustomersDot rejected the request' do
        it 'logs the error without the request params and does not retry' do
          expect(logger).to receive(:error)
            .with(a_hash_including(log_params.stringify_keys).and(exclude('params'))).and_call_original

          expect { described_class.new.perform(*job_args) }.not_to raise_error
        end
      end

      context 'when the params come from an add-on seat assignment' do
        let(:iterable_params) { { 'namespace_id' => non_existing_record_id, 'work_email' => 'user@example.com' } }

        let(:log_params) do
          { Labkit::Fields::GL_USER_ID => nil, Labkit::Fields::GL_NAMESPACE_ID => non_existing_record_id }
        end

        it 'logs the namespace instead of the user' do
          expect(logger).to receive(:error)
            .with(a_hash_including(log_params).and(exclude('params'))).and_call_original

          described_class.new.perform(*job_args)
        end
      end

      context 'when CustomersDot is unavailable' do
        let(:status) { 503 }
        let(:unavailable) { true }

        it 'logs the error and raises so the job is retried' do
          expect(logger).to receive(:error).with(hash_including(log_params.stringify_keys)).and_call_original

          expect { described_class.new.perform(*job_args) }
            .to raise_error(described_class::CreateIterableTriggerError)
        end
      end

      context 'when the failure is not a CustomersDot rejection' do
        using RSpec::Parameterized::TableSyntax

        where(:status) { [408, 429, 520, 524] }

        with_them do
          it 'raises so the job is retried' do
            expect { described_class.new.perform(*job_args) }
              .to raise_error(described_class::CreateIterableTriggerError)
          end
        end
      end

      context 'when the result has no CustomersDot payload' do
        let(:result) { ServiceResponse.error(message: '_some_error_') }

        it 'raises so the job is retried' do
          expect { described_class.new.perform(*job_args) }
            .to raise_error(described_class::CreateIterableTriggerError)
        end
      end
    end
  end

  describe '.sidekiq_retry_in' do
    using RSpec::Parameterized::TableSyntax

    subject(:retry_in) { described_class.sidekiq_retry_in_block.call(count, exception, {}) }

    let(:exception) { described_class::CreateIterableTriggerError.new }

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
    let(:job) do
      { 'jid' => '123', 'args' => [{ 'uid' => 1, 'namespace_id' => 2, 'work_email' => 'user@example.com' }] }
    end

    it 'logs the dropped trigger without its params' do
      expect(Gitlab::AppLogger).to receive(:error).with(
        class: described_class.name,
        message: 'Iterable trigger dropped after retries were exhausted',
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
