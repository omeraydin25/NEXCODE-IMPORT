# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MergeTrains::CreatePipelineService, feature_category: :continuous_integration do
  include Ci::PipelineMessageHelpers

  shared_examples_for 'MergeTrains::CreatePipelineService' do
    let_it_be(:maintainer) { create(:user) }
    let_it_be_with_reload(:project) { create(:project, :repository, :auto_devops, merge_pipelines_enabled: true, merge_trains_enabled: true, maintainers: maintainer) }

    let(:service) { described_class.new(project, maintainer) }
    let(:previous_ref) { 'refs/heads/master' }
    let(:timings) { MergeTrains::RefreshTimings.new }

    before do
      stub_licensed_features(merge_pipelines: true, merge_trains: true)
      allow(timings).to receive(:instrument).and_call_original

      unless project.merge_pipelines_enabled == true && project.merge_trains_enabled == true
        project.update!(merge_pipelines_enabled: true, merge_trains_enabled: true)
      end
    end

    describe '#execute' do
      subject { service.execute(merge_request, previous_ref, create_mergeable_ref, timings: timings) }

      let!(:merge_request) do
        create(
          :merge_request,
          :on_train,
          train_creator: maintainer,
          source_branch: 'feature', source_project: project,
          target_branch: 'master', target_project: project,
          merge_status: 'unchecked'
        )
      end

      shared_examples_for 'returns an error' do
        let(:expected_reason) { 'unknown' }

        specify do
          expect(subject[:status]).to eq(:error)
          expect(subject[:message]).to match expected_reason
        end
      end

      context 'when merge trains setting is disabled' do
        before do
          project.update!(merge_trains_enabled: false)
        end

        it_behaves_like 'returns an error' do
          let(:expected_reason) { 'merge trains are disabled.' }
        end

        it 'times nothing' do
          subject

          expect(timings).not_to have_received(:instrument)
        end
      end

      context 'when merge request is not on a merge train' do
        let!(:merge_request) do
          create(
            :merge_request,
            source_branch: 'feature', source_project: project,
            target_branch: 'master', target_project: project
          )
        end

        it_behaves_like 'returns an error' do
          let(:expected_reason) { 'merge request is not on a merge train' }
        end
      end

      context 'when prepared merge ref successfully' do
        context 'when .gitlab-ci.yml has only: [merge_requests] specification' do
          let(:ci_yaml) do
            { test: { stage: 'test', script: 'echo', only: ['merge_requests'] } }
          end

          before do
            stub_ci_pipeline_yaml_file(YAML.dump(ci_yaml))
          end

          it 'creates train ref' do
            expect(expected_ref_creation_service).to receive(:new).with(hash_including(
              expected_ref_creation_service_args
            )).and_call_original

            expect { subject }
              .to change { merge_request.project.repository.ref_exists?(merge_request.train_ref_path) }
                    .from(false).to(true)
          end

          it 'times the train ref build and the pipeline creation' do
            subject

            expect(timings).to have_received(:instrument).with(:train_ref)
            expect(timings).to have_received(:instrument).with(:pipeline_creation)
          end

          it 'calls Ci::CreatePipelineService for creating pipeline on train ref' do
            expect_next_instance_of(Ci::CreatePipelineService, project, maintainer, hash_including(ref: merge_request.train_ref_path)) do |pipeline_service|
              expect(pipeline_service).to receive(:execute)
                                            .with(:merge_request_event, hash_including(merge_request: merge_request)).and_call_original
            end

            subject
          end

          context 'when previous_ref is a train ref' do
            let(:previous_ref) { 'refs/merge-requests/999/train' }
            let(:previous_ref_sha) { project.repository.commit('refs/merge-requests/999/train').sha }

            context 'when previous_ref exists' do
              before do
                project.repository.create_ref('master', previous_ref)
              end

              after do
                project.repository.delete_refs(previous_ref)
              end

              it 'creates train ref with the specified ref' do
                subject

                commit = project.repository.commit(merge_request.train_ref_path)
                expect(commit.parent_ids[1]).to eq(merge_request.diff_head_sha)
                expect(commit.parent_ids[0]).to eq(previous_ref_sha)
              end
            end

            context 'when previous_ref does not exist' do
              it_behaves_like 'returns an error' do
                let(:expected_reason) { '3:Invalid merge source' }
              end
            end

            context 'when there is a conflict on merge ref creation' do
              before do
                project.repository.create_ref('master', previous_ref)

                allow(project.repository).to receive(:merge_to_ref) do
                  raise Gitlab::Git::CommandError, 'Failed to create merge commit'
                end
              end

              it_behaves_like 'returns an error' do
                let(:expected_reason) { 'Failed to create merge commit' }
              end
            end
          end

          context 'when previous_ref is nil' do
            let(:previous_ref) { nil }

            it_behaves_like 'returns an error' do
              let(:expected_reason) { 'previous ref is not specified' }
            end
          end
        end

        context 'when .gitlab-ci.yml does not have only: [merge_requests] specification' do
          it_behaves_like 'returns an error' do
            let(:expected_reason) { sanitize_message(::Ci::Pipeline.rules_failure_message) }
          end
        end
      end

      context 'when failed to prepare merge ref' do
        before do
          check_service = double
          allow(expected_ref_creation_service).to receive(:new) { check_service }
          allow(check_service).to receive(:execute).and_return({ status: :error, message: 'Merge ref was not found' })
        end

        it_behaves_like 'returns an error' do
          let(:expected_reason) { 'Merge ref was not found' }
        end

        it 'times the train ref build only' do
          subject

          expect(timings).to have_received(:instrument).with(:train_ref)
          expect(timings).not_to have_received(:instrument).with(:pipeline_creation)
        end
      end

      context 'when building the train ref raises' do
        before do
          allow_next_instance_of(expected_ref_creation_service) do |ref_service|
            allow(ref_service).to receive(:execute).and_raise(GRPC::DeadlineExceeded)
          end
        end

        it 'times the train ref build' do
          expect { subject }.to raise_error(GRPC::DeadlineExceeded)

          expect(timings).to have_received(:instrument).with(:train_ref)
        end
      end
    end
  end

  context 'when creating mergeable refs' do
    let(:create_mergeable_ref) { true }
    let(:expected_ref_creation_service) { MergeTrains::CreateRefService }
    let(:expected_ref_creation_service_args) do
      {
        current_user: merge_request.merge_user,
        merge_request: merge_request,
        source_sha: merge_request.diff_head_sha,
        first_parent_ref: previous_ref
      }
    end

    it_behaves_like 'MergeTrains::CreatePipelineService'
  end

  context 'when not creating a mergeable ref' do
    let(:create_mergeable_ref) { false }
    let(:expected_ref_creation_service) { MergeRequests::MergeToRefService }
    let(:expected_ref_creation_service_args) do
      {
        params: hash_including(
          commit_message: MergeTrains::MergeCommitMessage.legacy_value(merge_request, previous_ref)
        )
      }
    end

    it_behaves_like 'MergeTrains::CreatePipelineService'
  end
end
