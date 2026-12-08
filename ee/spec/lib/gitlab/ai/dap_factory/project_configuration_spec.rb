# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration, feature_category: :dap_triggers do
  let(:stage_class) { described_class::Stage }
  let(:build_stage) do
    stage_class.new(key: 'build', enabled: true, manual: false, checkpoint: false, flow: 'developer/v1',
      mark_merge_requests_ready: false, metadata: nil, status: 'In progress')
  end

  let(:verify) do
    stage_class.new(key: 'verify', enabled: true, manual: true, checkpoint: false, flow: nil,
      mark_merge_requests_ready: false, metadata: nil, status: 'Verify')
  end

  let(:stages) do
    described_class::STAGES.map do |key|
      { 'build' => build_stage, 'verify' => verify }.fetch(key) { stage_class.disabled(key) }
    end
  end

  subject(:configuration) do
    described_class.new(schema: 2, name: 'Factory', stages: stages, plan_approved_status: 'Approved',
      review: described_class::Review.new(reviewer: nil, max_fix_runs: nil))
  end

  describe '.new' do
    it 'defaults the optional members to nil' do
      expect(configuration).to have_attributes(description: nil, visibility: nil, yaml: nil,
        definition_version: nil)
    end
  end

  describe 'Stage.disabled' do
    it 'returns a disabled Stage without a checkpoint' do
      expect(stage_class.disabled('build', status: 'Build')).to have_attributes(key: 'build', enabled?: false,
        manual?: false, checkpoint?: false, flow: nil, mark_merge_requests_ready: false, status: 'Build')
    end

    it 'keeps the checkpoint on review' do
      expect(stage_class.disabled('review')).to be_checkpoint
    end
  end

  describe 'Stage#runs_flow?' do
    it 'is true only for an enabled Stage that is not manual', :aggregate_failures do
      expect(build_stage).to be_runs_flow
      expect(verify).not_to be_runs_flow
      expect(stage_class.disabled('ship')).not_to be_runs_flow
    end
  end

  describe '#stage' do
    it 'finds the Stage by key', :aggregate_failures do
      expect(configuration.stage(:build)).to eq(build_stage)
      expect(configuration.stage('deploy')).to be_nil
    end
  end

  describe '#status' do
    it 'returns the status of a Stage or of plan_approved', :aggregate_failures do
      expect(configuration.status('build')).to eq('In progress')
      expect(configuration.status(:plan_approved)).to eq('Approved')
      expect(configuration.status('triage')).to be_nil
      expect(configuration.status('deploy')).to be_nil
    end
  end

  describe '#next_enabled_stage_after' do
    it 'returns the next enabled Stage', :aggregate_failures do
      expect(configuration.next_enabled_stage_after('triage')).to eq(build_stage)
      expect(configuration.next_enabled_stage_after(:build)).to eq(verify)
      expect(configuration.next_enabled_stage_after('verify')).to be_nil
      expect(configuration.next_enabled_stage_after('deploy')).to be_nil
    end
  end
end
