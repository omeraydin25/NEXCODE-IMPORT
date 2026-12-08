# frozen_string_literal: true

RSpec.shared_examples 'cluster cleanup worker base specs' do
  it 'transitions to errored if sidekiq retries exhausted' do
    job = { 'args' => [cluster.id, 0], 'jid' => '123' }

    described_class.sidekiq_retries_exhausted_block.call(job)

    expect(cluster.reload.cleanup_status_name).to eq(:cleanup_errored)
  end

  it 'logs the error type if sidekiq retries exhausted' do
    job = { 'args' => [cluster.id, 0], 'jid' => '123', 'error_message' => 'boom' }
    logger = instance_double(Gitlab::Kubernetes::Logger)
    allow(Gitlab::Kubernetes::Logger).to receive(:build).and_return(logger)

    expect(logger).to receive(:error).with(
      hash_including(Labkit::Fields::ERROR_TYPE => 'StandardError', message: 'boom')
    )

    described_class.sidekiq_retries_exhausted_block.call(job, StandardError.new('boom'))
  end
end
