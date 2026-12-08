# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::JobScopedRunnerTokenAuthFinder, feature_category: :continuous_integration do
  let_it_be(:job) { create(:ci_build, :running, runner_manager: create(:ci_runner_manager)) }

  let(:token) { ::Ci::JobScopedRunnerToken.encode(job) }

  describe '#execute!' do
    subject(:execute) { described_class.new(token: token).execute! }

    it { is_expected.to eq(job) }

    context 'when the token has expired' do
      before do
        token # signed before the example moves the clock past its expiry
      end

      it 'raises an expired token error for the job' do
        travel_to(::Ci::JobToken::Jwt.expire_time(job) + 2.minutes) do
          expect { execute }.to raise_error(Ci::AuthJobFinder::ExpiredJobTokenError) { |error|
            expect(error.job).to eq(job)
          }
        end
      end
    end

    context 'when the job no longer exists' do
      let(:deleted_job) do
        build_stubbed(:ci_build, id: non_existing_record_id, runner: job.runner, runner_manager: job.runner_manager)
      end

      let(:token) { ::Ci::JobScopedRunnerToken.encode(deleted_job) }

      it { is_expected.to be_nil }
    end

    context 'when the token is a CI job token' do
      let(:token) { job.token }

      it { is_expected.to be_nil }
    end
  end
end
