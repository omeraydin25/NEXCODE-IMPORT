# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ci::BuildCancelService, feature_category: :continuous_integration do
  let_it_be(:user) { create(:user) }
  let_it_be(:project) { create(:project, :repository) }
  let_it_be(:pipeline) { create(:ci_pipeline, project: project, ref: 'develop') }

  describe '#execute' do
    subject(:execute) { described_class.new(build, user).execute }

    context 'when user is authorized to cancel the build' do
      before_all do
        project.add_developer(user)
      end

      context 'when build is cancelable' do
        let!(:build) { create(:ci_build, :cancelable, pipeline: pipeline) }

        it 'transits build to canceled', :aggregate_failures do
          response = execute

          expect(response).to be_success
          expect(response.payload.reload).to be_canceled
        end

        it 'creates a job intervention record', :aggregate_failures do
          expect { execute }.to change { Ci::JobIntervention.count }.by(1)

          intervention = Ci::JobIntervention.find_by(job_id: build.id, partition_id: build.partition_id)
          expect(intervention).to be_present
          expect(intervention.user_id).to eq(user.id)
          expect(intervention.project_id).to eq(project.id)
          expect(intervention.canceled_at).to be_present
          expect(intervention.cancellation_reason).to eq('user_canceled')
        end

        it 'does not record when the cancel transition fails', :aggregate_failures do
          allow(build).to receive(:cancel).and_return(false)

          expect { execute }.not_to change { Ci::JobIntervention.count }
        end

        context 'when recording the intervention fails' do
          before do
            allow(Ci::JobIntervention).to receive(:record_cancellation).and_raise(StandardError, 'boom')
          end

          it 'still cancels the build and tracks the error', :aggregate_failures do
            expect(Gitlab::ErrorTracking).to receive(:track_exception)
              .with(an_instance_of(StandardError), project_id: project.id, job_id: build.id)

            response = execute

            expect(response).to be_success
            expect(response.payload.reload).to be_canceled
          end
        end
      end

      context 'when track_job_interventions is disabled' do
        let!(:build) { create(:ci_build, :cancelable, pipeline: pipeline) }

        before do
          stub_feature_flags(track_job_interventions: false)
        end

        it 'does not create a job intervention record' do
          expect { execute }.not_to change { Ci::JobIntervention.count }
        end
      end

      context 'when build is not cancelable' do
        let!(:build) { create(:ci_build, :canceled, pipeline: pipeline) }

        it 'responds with unprocessable entity', :aggregate_failures do
          response = execute

          expect(response).to be_error
          expect(response.reason).to eq(:unprocessable_entity)
        end
      end

      context 'when build is force cancelable' do
        let!(:build) { create(:ci_build, :canceling, pipeline: pipeline) }

        it 'responds to default request with unprocessable entity', :aggregate_failures do
          response = execute

          expect(response).to be_error
          expect(response.reason).to eq(:unprocessable_entity)
        end

        context 'for a force_cancel request' do
          let(:force_execute) { described_class.new(build, user, true).execute }
          let_it_be(:other_user) { create(:user) }

          context 'as a developer on the project' do
            it 'responds with unprocessable entity', :aggregate_failures do
              response = force_execute

              expect(response).to be_error
              expect(response.reason).to eq(:unprocessable_entity)
            end
          end

          context 'as a maintainer on the project' do
            before_all do
              project.add_maintainer(user)
            end

            it 'transits build to canceled', :aggregate_failures do
              response = force_execute

              expect(response).to be_success
              expect(response.payload.reload).to be_canceled
            end

            it 'creates a force_canceled job intervention record', :aggregate_failures do
              expect { force_execute }.to change { Ci::JobIntervention.count }.by(1)

              intervention = Ci::JobIntervention.find_by(job_id: build.id, partition_id: build.partition_id)
              expect(intervention.cancellation_reason).to eq('force_canceled')
              expect(intervention.user_id).to eq(user.id)
            end

            context 'when the job was already canceled by someone else' do
              before do
                Ci::JobIntervention.record_cancellation(build: build, user: other_user)
              end

              it 'overwrites the reason and user on the existing row', :aggregate_failures do
                expect { force_execute }.not_to change { Ci::JobIntervention.count }

                intervention = Ci::JobIntervention.find_by(job_id: build.id, partition_id: build.partition_id)
                expect(intervention.cancellation_reason).to eq('force_canceled')
                expect(intervention.user_id).to eq(user.id)
              end
            end
          end
        end
      end
    end

    context 'when user is not authorized to cancel the build' do
      let!(:build) { create(:ci_build, :cancelable, pipeline: pipeline) }

      it 'responds with forbidden', :aggregate_failures do
        response = execute

        expect(response).to be_error
        expect(response.reason).to eq(:forbidden)
      end
    end

    context 'with rate limiting', :clean_gitlab_redis_rate_limiting, :freeze_time do
      let(:build) { create(:ci_build, :running, pipeline: pipeline) }
      let(:other_build) { create(:ci_build, :running, pipeline: pipeline) }
      let(:throttle_message) { ::Gitlab::ApplicationRateLimiter.throttled_error_message }

      before_all do
        project.add_developer(user)
      end

      def cancel(build_to_cancel = build)
        described_class.new(build_to_cancel, user).execute
      end

      it 'does not throttle the first cancel' do
        expect(cancel).to be_success
      end

      it 'throttles the sixth cancel of the same job in a minute, counting rejected calls', :aggregate_failures do
        5.times { cancel }

        throttled = cancel

        expect(throttled).to be_error
        expect(throttled.reason).to eq(:rate_limited)
        expect(throttled.message).to eq(throttle_message)
        expect(throttled.payload).to include(job: build, reason: :rate_limited)
      end

      context 'when the per-project limit is exceeded' do
        before do
          stub_application_setting(job_cancel_limit_per_user_project: 1)
        end

        it 'throttles a cancel of a different job in the same project' do
          expect(cancel).to be_success

          expect(cancel(other_build).reason).to eq(:rate_limited)
        end
      end

      context 'when the per-project limit is disabled with 0' do
        before do
          stub_application_setting(job_cancel_limit_per_user_project: 0)
        end

        it 'does not apply the per-project limit but still enforces the per-job limit' do
          5.times { cancel(create(:ci_build, :running, pipeline: pipeline)) }
          expect(cancel(other_build).reason).not_to eq(:rate_limited)

          5.times { cancel }
          expect(cancel.reason).to eq(:rate_limited)
        end
      end

      context 'with a different user' do
        let_it_be(:other_user) { create(:user, developer_of: project) }

        before do
          stub_application_setting(job_cancel_limit_per_user_project: 1)
        end

        it 'keeps separate buckets per user' do
          expect(cancel).to be_success
          expect(cancel(other_build).reason).to eq(:rate_limited)

          expect(described_class.new(other_build, other_user).execute).to be_success
        end
      end

      context 'when the user cannot cancel the job' do
        let(:user) { create(:user) }

        before do
          stub_application_setting(job_cancel_limit_per_user_project: 1)
        end

        it 'counts the rejected call against the bucket', :aggregate_failures do
          expect(cancel.reason).to eq(:forbidden)

          expect(cancel(other_build).reason).to eq(:rate_limited)
        end
      end

      it 'logs the throttled call' do
        allow(Gitlab::AppJsonLogger).to receive(:info)
        stub_application_setting(job_cancel_limit_per_user_project: 1)

        cancel
        cancel(other_build)

        expect(Gitlab::AppJsonLogger).to have_received(:info).with(
          a_hash_including(
            Labkit::Fields::CLASS_NAME => described_class.to_s,
            message: 'Job cancel rate limit exceeded',
            rate_limit: 'job_cancel_per_project',
            Labkit::Fields::GL_PROJECT_ID => project.id,
            job_id: other_build.id,
            Labkit::Fields::GL_USER_ID => user.id
          )
        ).once
      end

      it 'logs the per-job limit when it fires' do
        allow(Gitlab::AppJsonLogger).to receive(:info)

        6.times { cancel }

        expect(Gitlab::AppJsonLogger).to have_received(:info).with(
          a_hash_including(message: 'Job cancel rate limit exceeded', rate_limit: 'job_cancel')
        ).once
      end
    end
  end
end
