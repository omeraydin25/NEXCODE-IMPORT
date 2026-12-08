# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Ai::DuoWorkflows::FlowMetadata, feature_category: :duo_agent_platform do
  let(:started) do
    { 'flow_id' => 'developer', 'schema_version' => 'v1', 'flow_version' => '^4.0.0',
      'flow_version_constraint' => '^4.0.0' }
  end

  describe '.started' do
    it 'records the flow and marks it as recorded by Rails' do
      json = described_class.started(flow_config_id: 'developer', flow_config_schema_version: 'v1',
        flow_version: '^4.0.0')

      expect(::Gitlab::Json::SafeParser.parse(json)).to eq(started)
    end

    it 'omits a missing schema version' do
      json = described_class.started(flow_config_id: 'chat', flow_config_schema_version: nil, flow_version: '^1.0.0')

      expect(::Gitlab::Json::SafeParser.parse(json))
        .to eq('flow_id' => 'chat', 'flow_version' => '^1.0.0', 'flow_version_constraint' => '^1.0.0')
    end

    it 'records nothing for a flow Rails does not resolve' do
      expect(described_class.started({})).to be_nil
      expect(described_class.started(nil)).to be_nil
      expect(described_class.started(flow_config_id: 'developer', flow_version: nil)).to be_nil
    end
  end

  describe '.narrowed' do
    subject(:narrowed) { described_class.narrowed(stored&.to_json, reported) }

    let(:stored) { started }
    let(:reported) { { flow_id: 'developer', schema_version: 'v1', flow_version: '4.0.0' }.to_json }

    it 'takes the reported version when it fits the constraint' do
      expect(::Gitlab::Json::SafeParser.parse(narrowed)).to eq(started.merge('flow_version' => '4.0.0'))
    end

    context 'when the session started on an exact version' do
      let(:stored) do
        started.merge('flow_version' => '2.1.0-interactive', 'flow_version_constraint' => '2.1.0-interactive')
      end

      let(:reported) { { flow_id: 'developer', schema_version: 'v1', flow_version: '2.1.0-interactive' }.to_json }

      it 'keeps that version' do
        expect(::Gitlab::Json::SafeParser.parse(narrowed)).to eq(stored)
      end
    end

    context 'when the flow has no schema version' do
      let(:stored) { { 'flow_id' => 'chat', 'flow_version' => '^1.0.0', 'flow_version_constraint' => '^1.0.0' } }
      let(:reported) { { flow_id: 'chat', flow_version: '1.2.0' }.to_json }

      it 'takes the reported version' do
        expect(::Gitlab::Json::SafeParser.parse(narrowed)).to eq(stored.merge('flow_version' => '1.2.0'))
      end
    end

    where(:case_name, :reported_metadata) do
      [
        ['a version outside the constraint', { flow_id: 'developer', schema_version: 'v1', flow_version: '9.0.0-dev' }],
        ['another flow', { flow_id: 'gitlab_duo_mention_assistant', schema_version: 'v1', flow_version: '4.0.0' }],
        ['another schema version', { flow_id: 'developer', schema_version: 'experimental', flow_version: '4.0.0' }],
        ['a version that is not a string', { flow_id: 'developer', schema_version: 'v1', flow_version: 4 }]
      ]
    end

    with_them do
      let(:reported) { reported_metadata.to_json }

      it 'keeps the recorded flow' do
        expect(narrowed).to be_nil
      end
    end

    context 'when the report is not valid JSON' do
      let(:reported) { '{not json' }

      it 'keeps the recorded flow' do
        expect(narrowed).to be_nil
      end
    end

    context 'when nothing is reported' do
      let(:reported) { nil }

      it 'keeps the recorded flow' do
        expect(narrowed).to be_nil
      end
    end

    context 'when a job recorded its run version' do
      let(:stored) { started.merge('run_flow_version' => '^4.0.0') }

      it 'keeps it' do
        expect(::Gitlab::Json::SafeParser.parse(narrowed)).to include('run_flow_version' => '^4.0.0')
      end
    end

    context 'when Rails recorded no flow' do
      let(:stored) { nil }
      let(:reported) { { flow_id: 'developer', schema_version: 'v1', flow_version: '2.0.0-interactive' }.to_json }

      it 'stores the report as sent' do
        expect(narrowed).to eq(reported)
      end

      context 'when the report carries keys other than the flow identity' do
        let(:reported) do
          { flow_id: 'bl_security', flow_version: '1.0.0', flow_version_constraint: '1.0.0',
            run_flow_version: '1.0.0', resource_revision: 'abc123', future_key: 'x' }.to_json
        end

        it 'keeps only the identity keys, so it never passes as a Rails record', :aggregate_failures do
          expect(::Gitlab::Json::SafeParser.parse(narrowed))
            .to eq('flow_id' => 'bl_security', 'flow_version' => '1.0.0')
          expect(described_class.run_claims(narrowed)).to eq({})
          expect(described_class.pinned_params(narrowed)).to be_nil
          expect(described_class.revision(narrowed)).to be_nil
        end
      end
    end
  end

  describe '.with_run_version' do
    subject(:recorded) { described_class.with_run_version(stored&.to_json, params) }

    let(:stored) { started.merge('flow_version' => '4.1.0') }
    let(:params) { { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^4.0.0' } }

    it 'records the version the job starts with' do
      expect(::Gitlab::Json::SafeParser.parse(recorded)).to eq(stored.merge('run_flow_version' => '^4.0.0'))
    end

    context 'when the same version is already recorded' do
      let(:stored) { started.merge('run_flow_version' => '^4.0.0') }

      it 'keeps the stored value' do
        expect(recorded).to be_nil
      end
    end

    where(:case_name, :job_params) do
      [
        ['another flow', { flow_config_id: 'chat', flow_config_schema_version: 'v1', flow_version: '^4.0.0' }],
        ['another schema', { flow_config_id: 'developer', flow_config_schema_version: 'experimental',
                             flow_version: '^4.0.0' }],
        ['no version', { flow_config_id: 'developer', flow_config_schema_version: 'v1' }],
        ['an inline config', { flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^4.0.0',
                               flow_config: { 'version' => 'v1' } }]
      ]
    end

    with_them do
      let(:params) { job_params }

      it 'records nothing for a new record' do
        expect(recorded).to be_nil
      end

      context 'when a previous job recorded a version' do
        let(:stored) { started.merge('run_flow_version' => '^4.0.0') }

        it 'clears it' do
          expect(::Gitlab::Json::SafeParser.parse(recorded)).to eq(started)
        end
      end
    end

    it 'returns nil when Rails recorded no flow' do
      expect(described_class.with_run_version(started.except('flow_version_constraint').to_json, params)).to be_nil
      expect(described_class.with_run_version(nil, params)).to be_nil
      expect(described_class.with_run_version(started.to_json, nil)).to be_nil
    end
  end

  describe '.run_claims' do
    it 'returns the flow and the version the job started with' do
      json = started.merge('flow_version' => '4.1.0', 'run_flow_version' => '^4.0.0').to_json

      expect(described_class.run_claims(json))
        .to eq(flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '^4.0.0')
    end

    it 'omits a missing schema version' do
      json = { 'flow_id' => 'chat', 'flow_version' => '^1.0.0', 'flow_version_constraint' => '^1.0.0',
               'run_flow_version' => '^1.0.0' }.to_json

      expect(described_class.run_claims(json)).to eq(flow_config_id: 'chat', flow_version: '^1.0.0')
    end

    it 'returns nothing until a job recorded its version' do
      expect(described_class.run_claims(started.to_json)).to eq({})
      expect(described_class.run_claims(started.merge('run_flow_version' => 4).to_json)).to eq({})
    end

    it 'returns nothing for a client-only report or malformed metadata' do
      expect(described_class.run_claims(started.except('flow_version_constraint')
        .merge('run_flow_version' => '^4.0.0').to_json)).to eq({})
      expect(described_class.run_claims('{not json')).to eq({})
      expect(described_class.run_claims(nil)).to eq({})
    end
  end

  describe '.pinned_params' do
    it 'returns the recorded flow' do
      expect(described_class.pinned_params(started.merge('flow_version' => '4.0.0').to_json))
        .to eq(flow_config_id: 'developer', flow_config_schema_version: 'v1', flow_version: '4.0.0')
    end

    it 'returns nil for a client-only report' do
      expect(described_class.pinned_params(started.except('flow_version_constraint').to_json)).to be_nil
    end

    it 'returns nil for values that are not strings' do
      expect(described_class.pinned_params(started.merge('flow_version' => 4).to_json)).to be_nil
    end

    it 'returns nil for malformed or missing metadata' do
      expect(described_class.pinned_params('{not json')).to be_nil
      expect(described_class.pinned_params('[]')).to be_nil
      expect(described_class.pinned_params(nil)).to be_nil
    end
  end

  describe '.with_revision' do
    it 'adds the revision to a record Rails owns' do
      json = described_class.with_revision(started.to_json, 'abc123')

      expect(::Gitlab::Json::SafeParser.parse(json)).to eq(started.merge('resource_revision' => 'abc123'))
    end

    it 'returns anything else unchanged', :aggregate_failures do
      client_report = started.except('flow_version_constraint').to_json

      expect(described_class.with_revision(client_report, 'abc123')).to eq(client_report)
      expect(described_class.with_revision(nil, 'abc123')).to be_nil
      expect(described_class.with_revision(started.to_json, nil)).to eq(started.to_json)
    end

    it 'keeps the revision when the first checkpoint narrows the version' do
      stored = described_class.with_revision(started.to_json, 'abc123')
      narrowed = described_class.narrowed(stored, started.merge('flow_version' => '4.1.0').to_json)

      expect(described_class.revision(narrowed)).to eq('abc123')
    end
  end

  describe '.revision' do
    it 'reads the revision from a record Rails owns', :aggregate_failures do
      expect(described_class.revision(started.merge('resource_revision' => 'abc123').to_json)).to eq('abc123')
      expect(described_class.revision(started.to_json)).to be_nil
      expect(described_class.revision(nil)).to be_nil
    end

    it 'ignores a revision in a client-only report' do
      report = started.except('flow_version_constraint').merge('resource_revision' => 'abc123')

      expect(described_class.revision(report.to_json)).to be_nil
    end
  end
end
