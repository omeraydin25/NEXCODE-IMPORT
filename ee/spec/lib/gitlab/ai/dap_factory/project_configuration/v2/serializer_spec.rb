# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Serializer, :aggregate_failures,
  feature_category: :dap_triggers do
  let(:parser) { Gitlab::Ai::DapFactory::ProjectConfiguration::V2::Parser }
  let(:content) do
    <<~YAML
      schema: 2
      name: Delivery
      status: { build: In dev, review: In review, plan_approved: Approved }
      stages:
        build: { enabled: true, flow: 42, metadata: { a: 1 } }
        review: { enabled: true, reviewer: duo-bot }
    YAML
  end

  let(:configuration) do
    parser.parse(content, Gitlab::Config::Loader::Yaml.new(content).load_raw!).configuration.with(definition_version: 1)
  end

  describe '.dump' do
    subject(:definition) { parser.dump(configuration) }

    it 'stores what the file says, the system values, and the file' do
      expect(definition).to include(
        'schema' => 2,
        'name' => 'Delivery',
        'status' => { 'build' => 'In dev', 'review' => 'In review', 'plan_approved' => 'Approved' },
        'system' => { 'definition_version' => 1 },
        'yaml_definition' => content
      )
      expect(definition).not_to include('description', 'visibility')
      expect(definition['stages']['build']).to eq('enabled' => true, 'manual' => false, 'checkpoint' => false,
        'mark_merge_requests_ready' => false, 'flow' => 42, 'metadata' => { 'a' => 1 })
      expect(definition['stages']['review']).to eq('enabled' => true, 'manual' => false, 'checkpoint' => true,
        'mark_merge_requests_ready' => false, 'reviewer' => 'duo-bot')
      expect(definition['stages']['triage']).to eq('enabled' => false, 'manual' => false, 'checkpoint' => false,
        'mark_merge_requests_ready' => false)
    end

    it 'leaves out the system block without a definition version' do
      expect(parser.dump(configuration.with(definition_version: nil))).not_to include('system')
    end
  end

  describe '.load' do
    it 'reads back the configuration it stored' do
      expect(parser.load(parser.dump(configuration))).to eq(configuration)
    end

    it 'reads no review settings when the review Stage is not stored' do
      definition = parser.dump(configuration)
      definition['stages'].delete('review')

      expect(parser.load(definition).review).to have_attributes(reviewer: nil, max_fix_runs: nil)
    end

    it 'reads a Stage that is not stored as disabled' do
      definition = parser.dump(configuration)
      definition['stages'].delete('ship')

      expect(parser.load(definition).stage('ship')).to eq(
        Gitlab::Ai::DapFactory::ProjectConfiguration::Stage.disabled('ship'))
    end
  end
end
