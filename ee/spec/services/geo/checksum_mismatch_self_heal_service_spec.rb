# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Geo::ChecksumMismatchSelfHealService, :geo, feature_category: :geo_replication, factory_default: :keep do
  include ::EE::GeoHelpers

  let_it_be(:primary) { create(:geo_node, :primary, checksum_mismatch_self_heal_cooldown_minutes: 60) }
  let_it_be(:project) { create_default(:project) }

  before do
    stub_current_geo_node(primary)
  end

  def failure_for(upload, retry_count: 3)
    {
      replicable_name: 'upload',
      replicable_id: upload.id,
      verification_retry_count: retry_count,
      context: { primary_checksum_at_mismatch: upload.verification_checksum }
    }
  end

  describe '#execute' do
    context 'when the record is verification_succeeded and the checksum still matches the reported one' do
      let!(:upload) { create(:upload, :verification_succeeded, verified_at: 2.hours.ago) }

      it 'marks it as verification_pending' do
        expect do
          described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute
        end.to change { upload.reload.verification_state }.to(Upload.verification_state_value(:verification_pending))
      end

      it 'returns the number of healed records' do
        result = described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute

        expect(result).to eq(1)
      end
    end

    context "when the primary's checksum has already changed since the secondary's report" do
      let!(:upload) { create(:upload, :verification_succeeded, verified_at: 2.hours.ago) }

      it 'does not mark it as verification_pending' do
        stale_failure = failure_for(upload).merge(context: { primary_checksum_at_mismatch: 'stale-checksum' })

        expect do
          described_class.new(geo_node_id: nil, failures: [stale_failure]).execute
        end.not_to change { upload.reload.verification_state }
      end
    end

    context 'when the current node is not the primary' do
      let!(:upload) { create(:upload, :verification_succeeded, verified_at: 2.hours.ago) }

      before do
        stub_current_geo_node(create(:geo_node))
      end

      it 'does not mark it as verification_pending' do
        expect do
          described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute
        end.not_to change { upload.reload.verification_state }
      end
    end

    context 'when the feature flag is disabled' do
      let!(:upload) { create(:upload, :verification_succeeded, verified_at: 2.hours.ago) }

      before do
        stub_feature_flags(geo_self_heal_checksum_mismatch: false)
      end

      it 'does not mark it as verification_pending' do
        expect do
          described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute
        end.not_to change { upload.reload.verification_state }
      end
    end

    context 'when the record was verified within the cooldown window' do
      let!(:upload) { create(:upload, :verification_succeeded, verified_at: 5.minutes.ago) }

      it 'does not mark it as verification_pending' do
        expect do
          described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute
        end.not_to change { upload.reload.verification_state }
      end
    end

    context 'when the record is already verification_pending or verification_started' do
      let!(:upload) { create(:upload, :verification_pending) }

      it 'does not raise and leaves the state unchanged' do
        expect do
          described_class.new(geo_node_id: nil, failures: [failure_for(upload)]).execute
        end.not_to change { upload.reload.verification_state }
      end
    end

    context 'when the record is verification_failed' do
      let!(:upload) { create(:upload, :verification_failed, verified_at: 5.minutes.ago) }

      it 'marks it as verification_pending regardless of the checksum or cooldown window' do
        # verification_failed clears the record's own checksum, but the
        # checksum reported by the secondary (the primary's checksum at the
        # time of the mismatch) is never nil in the real reporting flow, so
        # this must not be compared against the record's (now-nil) checksum.
        expect do
          described_class.new(
            geo_node_id: nil,
            failures: [{
              replicable_name: 'upload',
              replicable_id: upload.id,
              verification_retry_count: 3,
              context: { primary_checksum_at_mismatch: 'checksum-the-secondary-saw' }
            }]
          ).execute
        end.to change { upload.reload.verification_state }.to(Upload.verification_state_value(:verification_pending))
      end
    end

    context 'with multiple reported records' do
      it 'loads the verification state of all reported records in one query' do
        uploads = create_list(:upload, 2, :verification_succeeded, verified_at: 2.hours.ago)

        expect do
          described_class.new(geo_node_id: nil, failures: uploads.map { |upload| failure_for(upload) }).execute
        end.to make_queries_matching(/SELECT .+ FROM "upload_states"/, 1)
      end
    end

    context 'with an unknown replicable_name' do
      it 'does not raise' do
        failure = { replicable_name: 'not_a_replicable', replicable_id: 1, verification_retry_count: 3, context: {} }

        expect { described_class.new(geo_node_id: nil, failures: [failure]).execute }.not_to raise_error
      end
    end

    context 'with a project repository' do
      let_it_be(:repository_project) { create(:project) }
      let(:checksum) { 'abc' }
      let(:project_state) do
        create(:geo_project_state, project: repository_project, verification_checksum: checksum,
          verification_state: Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_succeeded],
          verified_at: verified_at)
      end

      let(:verified_at) { 2.hours.ago }

      def repository_failure
        {
          replicable_name: 'project_repository',
          replicable_id: repository_project.id,
          verification_retry_count: 3,
          context: { primary_checksum_at_mismatch: checksum }
        }
      end

      def execute
        described_class.new(geo_node_id: nil, failures: [repository_failure]).execute
      end

      def replica_comparison_state
        repository_project.reload.project_state.replica_comparison_state
      end

      context 'when the report is eligible for re-verification' do
        before do
          project_state
        end

        it 'marks the repository as suspected and sets it to pending', :aggregate_failures do
          expect(execute).to eq(1)

          expect(replica_comparison_state).to eq('suspected')
          expect(repository_project.project_state.verification_state)
            .to eq(Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_pending])
        end
      end

      context 'when the report is rejected because verified_at is within the cooldown' do
        let(:verified_at) { 5.minutes.ago }

        before do
          project_state
        end

        it 'marks the repository as suspected and does not set it to pending', :aggregate_failures do
          expect(execute).to eq(0)

          expect(replica_comparison_state).to eq('suspected')
          expect(repository_project.project_state.verification_state)
            .to eq(Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_succeeded])
        end
      end

      context 'when the repository is already in disagreement' do
        before do
          project_state.update_column(:replica_comparison_state, Geo::ProjectState.replica_comparison_states[:disagreement])
        end

        it 'keeps it in disagreement' do
          execute

          expect(replica_comparison_state).to eq('disagreement')
        end
      end

      context 'when the state row is missing' do
        it 'does not raise and does not mark anything', :aggregate_failures do
          expect { execute }.not_to raise_error
          expect(Geo::ProjectState.where(project_id: repository_project.id)).to be_empty
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(geo_replica_checksum_comparison: false)
          project_state
        end

        it 'does not mark the repository and still sets it to pending', :aggregate_failures do
          expect(execute).to eq(1)

          expect(replica_comparison_state).to eq('none')
          expect(repository_project.project_state.verification_state)
            .to eq(Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_pending])
        end
      end

      context 'when the state primary key differs from the project ID' do
        let(:other_state) { Geo::ProjectState.find_by!(project: create(:project)) }
        let(:project_state) do
          create(:geo_project_state, id: repository_project.id + 1000, project: repository_project,
            verification_checksum: checksum,
            verification_state: Geo::VerificationState::VERIFICATION_STATE_VALUES[:verification_succeeded],
            verified_at: verified_at)
        end

        before do
          project_state
          other_state
        end

        it 'marks only the reported row', :aggregate_failures do
          expect(project_state.id).not_to eq(repository_project.id)

          execute

          expect(project_state.reload).to be_replica_comparison_suspected
          expect(other_state.reload).to be_replica_comparison_none
        end
      end
    end

    context 'with a container repository' do
      let!(:container_repository) { create(:container_repository) }

      before do
        create(:geo_container_repository_state, :verification_succeeded, container_repository: container_repository,
          verified_at: 2.hours.ago)
      end

      it 'does not attempt to mark the state and still heals it', :aggregate_failures do
        failure = {
          replicable_name: 'container_repository',
          replicable_id: container_repository.id,
          verification_retry_count: 3,
          context: { primary_checksum_at_mismatch: 'abc' }
        }

        expect(Geo::ContainerRepositoryState.new).not_to respond_to(:mark_replica_comparison_suspected!)
        expect(described_class.new(geo_node_id: nil, failures: [failure]).execute).to eq(1)
      end
    end
  end

  describe 'repository replicators' do
    it 'gives every repository replicator a state model with replica comparison state', :aggregate_failures do
      replicators = ::Gitlab::Geo::REPLICATOR_CLASSES.select do |replicator|
        replicator.include?(::Geo::RepositoryReplicatorStrategy)
      end
      state_classes = replicators.map { |replicator| replicator.model.verification_state_table_class }

      expect(state_classes).not_to be_empty
      expect(state_classes).to all(include(::Geo::ReplicaComparisonState))
    end
  end
end
