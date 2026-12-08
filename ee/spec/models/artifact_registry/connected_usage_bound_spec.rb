# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::ConnectedUsageBound, feature_category: :artifact_registry do
  let(:first_run_started_at) { Time.utc(2026, 8, 15, 9, 30) }
  let(:second_run_started_at) { Time.utc(2026, 8, 15, 10, 30) }

  describe '.last_run_started_at' do
    context 'when no connected run has succeeded' do
      it 'returns nil' do
        expect(described_class.last_run_started_at).to be_nil
      end
    end

    context 'when a connected run has succeeded' do
      it 'returns the stored start time' do
        described_class.store!(first_run_started_at)

        expect(described_class.last_run_started_at).to be_like_time(first_run_started_at)
      end
    end
  end

  describe '.store!' do
    it 'keeps one instance-wide value that the later run replaces' do
      described_class.store!(first_run_started_at)
      described_class.store!(second_run_started_at)

      expect(described_class.last_run_started_at).to be_like_time(second_run_started_at)
    end
  end
end
