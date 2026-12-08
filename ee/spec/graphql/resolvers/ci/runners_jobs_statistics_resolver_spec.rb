# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::Ci::RunnersJobsStatisticsResolver, '#resolve', feature_category: :fleet_visibility do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let(:obj) do
    instance_double(::Gitlab::Graphql::Pagination::Keyset::Connection, items: ::Ci::Runner.project_type, parent: nil)
  end

  let_it_be(:project_runner1) { create(:ci_runner, :project, projects: [project]) }
  let_it_be(:project_runner2) { create(:ci_runner, :project, projects: [project]) }
  let_it_be(:pipeline1) { create(:ci_pipeline, project: project) }
  let_it_be(:pipeline2) { create(:ci_pipeline, project: project) }

  before_all do
    freeze_time do
      create(
        :ci_build, :running, runner: project_runner1, pipeline: pipeline1,
        queued_at: 5.seconds.ago, started_at: 1.second.ago
      )
      create(
        :ci_build, :success, runner: project_runner2, pipeline: pipeline2,
        queued_at: 10.seconds.ago, started_at: 8.seconds.ago, finished_at: 7.seconds.ago
      )
      create(
        :ci_build, :success, runner: project_runner1, pipeline: pipeline2,
        queued_at: 10.seconds.ago, started_at: 9.seconds.ago, finished_at: 1.second.ago
      )
      create(
        :ci_build, :failed, runner: project_runner2, pipeline: pipeline1, queued_at: 2.minutes.ago,
        started_at: nil
      )
      create(
        :ci_build, :success, runner: project_runner2, pipeline: pipeline1,
        queued_at: 10.seconds.ago, started_at: 9.5.seconds.ago, finished_at: 1.second.ago
      )
    end
  end

  subject(:response) do
    resolve(
      described_class,
      obj: obj,
      ctx: { current_user: current_user },
      lookahead: positive_lookahead,
      arg_style: :internal
    )
  end

  context 'with admin', :enable_admin_mode do
    let_it_be(:current_user) { create(:admin) }

    context 'when licensed' do
      before do
        stub_licensed_features(runner_performance_insights: true)
      end

      context 'with no builds' do
        let(:obj) do
          instance_double(::Gitlab::Graphql::Pagination::Keyset::Connection,
            items: ::Ci::Runner.instance_type,
            parent: nil)
        end

        it 'retrieves expected fields with nil values' do
          expect(response.object).not_to be_nil
          expect(response.object).to match a_hash_including(
            queued_duration: {
              p50: nil,
              p75: nil,
              p90: nil,
              p95: nil,
              p99: nil
            }
          )
        end
      end

      context 'with builds' do
        let(:expected_job_statistics) do
          # expected percentiles are calculated by taking the `started_at - queued_at` values for the jobs
          # executed by all project runners and using PostgreSQL's PERCENTILE_CONT function.
          a_hash_including(
            queued_duration: {
              p50: 1.5.seconds,
              p75: 2.5.seconds,
              p90: 3.4.seconds,
              p95: 3.7.seconds,
              p99: 3.94.seconds
            }
          )
        end

        it 'returns jobs statistics' do
          expect(response).to be_an_instance_of(Types::Ci::JobsStatisticsType)
          expect(response.object).to match(expected_job_statistics)
        end

        it 'reads through the load balancer so the statement can run on a replica' do
          allow(::CommitStatus.connection).to receive(:select_all).and_call_original
          expect(::CommitStatus.connection).not_to receive(:execute)

          response

          expect(::CommitStatus.connection).to have_received(:select_all).with(/PERCENTILE_CONT/)
        end

        context 'with recent partitions' do
          before do
            allow(::Ci::Partition).to receive(:recent_ids).and_return([pipeline1.partition_id, pipeline2.partition_id])
          end

          it 'counts jobs on recent partitions' do
            expect(response.object).to match(expected_job_statistics)
          end
        end

        context 'when jobs are not on a recent partition' do
          before do
            allow(::Ci::Partition).to receive(:recent_ids).and_return([non_existing_record_id])
          end

          it 'excludes them from the statistics' do
            expect(response.object).to match(a_hash_including(
              queued_duration: { p50: nil, p75: nil, p90: nil, p95: nil, p99: nil }
            ))
          end
        end

        context 'when intervalstyle setting is configured to "postgres"' do
          it 'hadles durations properly' do
            # ActiveRecord cannot parse the 'postgres' intervalstyle, it returns nil
            # The setting is rolled back after the test case.
            Ci::Build.connection.execute("SET LOCAL intervalstyle='postgres'")

            expect(response).to be_an_instance_of(Types::Ci::JobsStatisticsType)
            expect(response.object).to match(expected_job_statistics)
          end
        end

        context 'with JOBS_LIMIT set to one lower than dataset size' do
          before do
            stub_const(
              'Resolvers::Ci::RunnersJobsStatisticsResolver::JOBS_LIMIT',
              ::Ci::Build.where.not(started_at: nil).count
            )
          end

          it 'ignores non-started job and does not affect statistics' do
            expect(response.object).to match(expected_job_statistics)
          end
        end

        context 'with RUNNERS_LIMIT set to one' do
          before do
            stub_const('Resolvers::Ci::RunnersJobsStatisticsResolver::RUNNERS_LIMIT', 1)
          end

          it 'returns statistics from latest runner' do
            # expected percentiles are calculated by taking the `started_at - queued_at` values for the jobs
            # executed by the first runner (`project_runner1`) and using PostgreSQL's PERCENTILE_CONT function.
            expect(response.object).to match(a_hash_including(
              queued_duration: {
                p50: 1.25.seconds,
                p75: 1.625.seconds,
                p90: 1.85.seconds,
                p95: 1.925.seconds,
                p99: 1.985.seconds
              }
            ))
          end
        end
      end
    end

    context 'when not licensed' do
      before do
        stub_licensed_features(runner_performance_insights: false)
      end

      it { is_expected.to be_nil }
    end
  end

  context 'with regular user' do
    let_it_be(:current_user) { create(:user) }

    context 'when licensed' do
      before do
        stub_licensed_features(runner_performance_insights: true)
      end

      it { is_expected.to be_nil }
    end
  end
end
