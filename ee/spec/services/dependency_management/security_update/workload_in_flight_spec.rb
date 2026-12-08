# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::WorkloadInFlight, :clean_gitlab_redis_shared_state,
  feature_category: :dependency_management do
  let_it_be(:project) { create(:project) }
  let(:ref) { 'dependency-management/batch/cargo/cargo-lock-0a1b2c3d' }

  describe '.claim' do
    it 'lets one claim through until it is released' do
      expect(described_class.claim(project, ref)).to be(true)
      expect(described_class.claim(project, ref)).to be(false)

      described_class.release(project, ref)

      expect(described_class.claim(project, ref)).to be(true)
    end

    it 'keeps claims for other branches and projects apart' do
      other_project = build_stubbed(:project)

      described_class.claim(project, ref)

      expect(described_class.claim(project, "#{ref}-other")).to be(true)
      expect(described_class.claim(other_project, ref)).to be(true)
    end

    it 'expires a claim nobody released after one period' do
      described_class.claim(project, ref)

      ttl = Gitlab::Redis::SharedState.with { |redis| redis.ttl(described_class.key_for(project, ref)) }

      expect(ttl).to be_within(10).of(described_class::PERIOD.to_i)
    end

    it 'refuses the claim and tracks the error when Redis is unreachable' do
      error = Redis::CannotConnectError.new
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(error)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, project_id: project.id)
      expect(described_class.claim(project, ref)).to be(false)
    end
  end

  describe '.source_refs' do
    it 'lists the claimed branches until they are released' do
      described_class.claim(project, ref)
      described_class.claim(project, "#{ref}-other")
      described_class.release(project, "#{ref}-other")

      expect(described_class.source_refs(project)).to eq([ref])
    end

    it 'drops a claim once it expires' do
      described_class.claim(project, ref)

      travel_to((described_class::PERIOD + 1.minute).from_now) do
        expect(described_class.source_refs(project)).to be_empty
      end
    end

    it 'keeps other projects apart' do
      described_class.claim(build_stubbed(:project), ref)

      expect(described_class.source_refs(project)).to be_empty
    end

    it 'is empty and tracks the error when Redis is unreachable' do
      error = Redis::CannotConnectError.new
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(error)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, project_id: project.id)
      expect(described_class.source_refs(project)).to eq([])
    end
  end

  describe '.release' do
    it 'tracks the error when Redis is unreachable' do
      error = Redis::CannotConnectError.new
      allow(Gitlab::Redis::SharedState).to receive(:with).and_raise(error)

      expect(Gitlab::ErrorTracking).to receive(:track_exception).with(error, project_id: project.id)
      expect(described_class.release(project, ref)).to be_nil
    end
  end
end
