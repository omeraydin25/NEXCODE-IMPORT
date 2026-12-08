# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SidekiqStatus::ServerMiddleware do
  describe '#call' do
    let(:jid) { '123' }
    let(:job) { { 'jid' => jid, 'status_expiration' => Gitlab::SidekiqStatus::DEFAULT_EXPIRATION } }
    let(:worker) { instance_double(ApplicationWorker) }
    let(:queue) { 'default' }

    context 'when job is a success' do
      it 'stops tracking of a job upon completion' do
        expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

        ret = described_class.new
          .call(worker, job, queue) { 10 }

        expect(ret).to eq(10)
      end
    end

    context 'when job raises an exception' do
      context 'when retry is not configured' do
        it 'stops tracking the job' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          expect do
            described_class.new
              .call(worker, job, queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end
      end

      context 'when retry is configured and retries remain' do
        it 'does not clear the jid so that it survives the retry wait period' do
          expect(Gitlab::SidekiqStatus).not_to receive(:unset)

          expect do
            described_class.new
              .call(worker, job.merge('retry' => 3), queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end

        it 'does not clear the jid on intermediate retries' do
          expect(Gitlab::SidekiqStatus).not_to receive(:unset)

          expect do
            described_class.new
              .call(worker, job.merge('retry' => 3, 'retry_count' => 1), queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end
      end

      context 'when retry is configured but retries are exhausted' do
        it 'stops tracking the job' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          expect do
            described_class.new
              .call(worker, job.merge('retry' => 3, 'retry_count' => 2), queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end
      end

      context 'when retry is set to false' do
        it 'stops tracking the job' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          expect do
            described_class.new
              .call(worker, job.merge('retry' => false), queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end
      end

      context 'when retry is set to 0' do
        it 'stops tracking the job' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          expect do
            described_class.new
              .call(worker, job.merge('retry' => 0), queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end
      end

      context 'when retry is set to true (non-integer, uses default configuration)' do
        let(:sidekiq_config) { instance_double(Sidekiq::Config) }

        before do
          allow(Sidekiq).to receive(:default_configuration).and_return(sidekiq_config)
          allow(sidekiq_config).to receive(:[]).with(:max_retries).and_return(3)
        end

        context 'when retries remain' do
          it 'does not clear the jid so that it survives the retry wait period' do
            expect(Gitlab::SidekiqStatus).not_to receive(:unset)

            expect do
              described_class.new
                .call(worker, job.merge('retry' => true), queue) { raise StandardError, "Failed" }
            end.to raise_error(StandardError, "Failed")
          end
        end

        context 'when retries are exhausted' do
          it 'stops tracking the job' do
            expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

            expect do
              described_class.new
                .call(worker, job.merge('retry' => true, 'retry_count' => 2), queue) { raise StandardError, "Failed" }
            end.to raise_error(StandardError, "Failed")
          end
        end
      end

      context 'when Sidekiq.default_configuration does not set max_retries' do
        let(:sidekiq_config) { instance_double(Sidekiq::Config) }

        before do
          allow(Sidekiq).to receive(:default_configuration).and_return(sidekiq_config)
          allow(sidekiq_config).to receive(:[]).with(:max_retries).and_return(nil)
        end

        context 'when retries remain' do
          it 'does not clear the jid, falling back to DEFAULT_MAX_RETRY_ATTEMPTS' do
            expect(Gitlab::SidekiqStatus).not_to receive(:unset)

            expect do
              described_class.new
                .call(worker, job.merge('retry' => true), queue) { raise StandardError, "Failed" }
            end.to raise_error(StandardError, "Failed")
          end
        end

        context 'when retries are exhausted using DEFAULT_MAX_RETRY_ATTEMPTS' do
          it 'stops tracking the job' do
            stub_const('Sidekiq::JobRetry::DEFAULT_MAX_RETRY_ATTEMPTS', 3)

            expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

            expect do
              described_class.new
                .call(worker, job.merge('retry' => true, 'retry_count' => 2), queue) { raise StandardError, "Failed" }
            end.to raise_error(StandardError, "Failed")
          end
        end
      end
    end

    context 'when job is interrupted by Sidekiq shutdown' do
      it 'does not clear the jid so that it survives re-enqueue' do
        expect(Gitlab::SidekiqStatus).not_to receive(:unset)

        expect do
          described_class.new
            .call(worker, job, queue) { raise Sidekiq::Shutdown }
        end.to raise_error(Sidekiq::Shutdown)
      end
    end

    context 'when job is deferred' do
      it 'does not clear the jid so that it survives the deferral' do
        expect(Gitlab::SidekiqStatus).not_to receive(:unset)

        described_class.new
          .call(worker, job.merge('deferred' => true), queue) { nil }
      end
    end

    context 'when the job carries status_expiration' do
      it 'does not check the feature flag' do
        expect(Feature).not_to receive(:disabled?).with(:sidekiq_status_unset_tracked_jobs_only, anything)
        expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

        described_class.new.call(worker, job, queue) { nil }
      end
    end

    context 'when the job does not carry status_expiration' do
      let(:job) { { 'jid' => jid } }

      before do
        stub_feature_flags(sidekiq_status_unset_tracked_jobs_only: true)
      end

      it 'does not unset the jid, because the client middleware never set it' do
        expect(Gitlab::SidekiqStatus).not_to receive(:unset)

        ret = described_class.new.call(worker, job, queue) { 10 }

        expect(ret).to eq(10)
      end

      it 'does not send a Redis command for the status key', :request_store do
        expect do
          described_class.new.call(worker, job, queue) { nil }
        end.not_to change { Gitlab::Instrumentation::Redis::QueuesMetadata.get_request_count }
      end

      it 'does not unset the jid when the job raises' do
        expect(Gitlab::SidekiqStatus).not_to receive(:unset)

        expect do
          described_class.new.call(worker, job, queue) { raise StandardError, "Failed" }
        end.to raise_error(StandardError, "Failed")
      end

      it 'does not check the feature flag when the job is deferred, will retry or is interrupted' do
        expect(Feature).not_to receive(:disabled?).with(:sidekiq_status_unset_tracked_jobs_only, anything)

        middleware = described_class.new
        middleware.call(worker, job.merge('deferred' => true), queue) { nil }

        expect do
          middleware.call(worker, job.merge('retry' => 3), queue) { raise StandardError, "Failed" }
        end.to raise_error(StandardError, "Failed")

        expect do
          middleware.call(worker, job, queue) { raise Sidekiq::Shutdown }
        end.to raise_error(Sidekiq::Shutdown)
      end

      context 'when the sidekiq_status_unset_tracked_jobs_only flag is disabled' do
        before do
          stub_feature_flags(sidekiq_status_unset_tracked_jobs_only: false)
        end

        it 'unsets the jid for every finished job' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          ret = described_class.new.call(worker, job, queue) { 10 }

          expect(ret).to eq(10)
        end

        it 'unsets the jid when the job raises and will not retry' do
          expect(Gitlab::SidekiqStatus).to receive(:unset).with(jid)

          expect do
            described_class.new.call(worker, job, queue) { raise StandardError, "Failed" }
          end.to raise_error(StandardError, "Failed")
        end

        it 'still does not unset the jid when the job is deferred' do
          expect(Gitlab::SidekiqStatus).not_to receive(:unset)

          described_class.new.call(worker, job.merge('deferred' => true), queue) { nil }
        end

        it 'still does not unset the jid when Sidekiq shuts down' do
          expect(Gitlab::SidekiqStatus).not_to receive(:unset)

          expect do
            described_class.new.call(worker, job, queue) { raise Sidekiq::Shutdown }
          end.to raise_error(Sidekiq::Shutdown)
        end
      end
    end
  end

  describe 'contract with the client middleware', :clean_gitlab_redis_queues_metadata do
    let(:worker_class) do
      Class.new do
        def self.name
          'SidekiqStatusContractWorker'
        end

        include ApplicationWorker

        feature_category :importers
        data_consistency :always
        idempotent!

        def perform; end
      end
    end

    let(:status_class) do
      Class.new(worker_class) do
        def self.name
          'SidekiqStatusContractExpiringWorker'
        end

        sidekiq_options status_expiration: 60
      end
    end

    let(:queue) { 'default' }

    before do
      stub_const('SidekiqStatusContractWorker', worker_class)
      stub_const('SidekiqStatusContractExpiringWorker', status_class)
      stub_feature_flags(sidekiq_status_unset_tracked_jobs_only: true)
    end

    def status_key_exists?(jid)
      Gitlab::Redis::QueuesMetadata.with { |redis| redis.exists?(Gitlab::SidekiqStatus::STATUS_KEY % jid) }
    end

    def run_server_middleware(klass, job)
      described_class.new.call(klass.new, job, queue) { nil }
    end

    shared_examples 'leaves no status key behind' do |tracked:|
      it 'removes the status key, or never wrote it, once the job finishes' do
        jid = enqueue
        job = klass.jobs.find { |j| j['jid'] == jid }

        expect(status_key_exists?(jid)).to eq(tracked)
        expect(job.key?('status_expiration')).to eq(tracked)

        run_server_middleware(klass, job)

        expect(status_key_exists?(jid)).to be(false)
      end
    end

    context 'with perform_async on a worker without status_expiration' do
      let(:klass) { worker_class }
      let(:enqueue) { klass.perform_async }

      it_behaves_like 'leaves no status key behind', tracked: false
    end

    context 'with perform_in on a worker without status_expiration' do
      let(:klass) { worker_class }
      let(:enqueue) { klass.perform_in(1.minute) }

      it_behaves_like 'leaves no status key behind', tracked: false
    end

    context 'with with_status.perform_async' do
      let(:klass) { worker_class }
      let(:enqueue) { klass.with_status.perform_async }

      it_behaves_like 'leaves no status key behind', tracked: true
    end

    context 'with with_status.perform_in' do
      let(:klass) { worker_class }
      let(:enqueue) { klass.with_status.perform_in(1.minute) }

      it_behaves_like 'leaves no status key behind', tracked: true
    end

    context 'with perform_async on a worker declaring status_expiration' do
      let(:klass) { status_class }
      let(:enqueue) { klass.perform_async }

      it_behaves_like 'leaves no status key behind', tracked: true
    end
  end
end
