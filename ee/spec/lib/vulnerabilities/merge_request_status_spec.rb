# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::MergeRequestStatus, feature_category: :vulnerability_management do
  describe '.entry' do
    it 'joins the source and status' do
      expect(described_class.entry('ai_workflow', described_class::MERGED)).to eq('ai_workflow:merged')
    end

    it 'raises for an unknown source' do
      expect { described_class.entry('ai_workflows', described_class::MERGED) }
        .to raise_error(ArgumentError, 'Unknown merge request link source: ai_workflows')
    end

    it 'raises for an unknown status' do
      expect { described_class.entry('ai_workflow', 'open') }
        .to raise_error(ArgumentError, 'Unknown merge request status: open')
    end
  end

  describe '.entries_by_vulnerability_id' do
    subject(:entries) { described_class.entries_by_vulnerability_id(links, merged_merge_request_ids) }

    let(:merged_merge_request_ids) { Set[10] }

    let(:links) do
      [
        build_link(1, 10, :ai_workflow),
        build_link(1, 11, :ai_workflow),
        build_link(1, 12, :auto_remediation),
        build_link(2, 11, :unknown),
        build_link(3, 10, :unknown, created_by_ai_workflow: true),
        build_link(3, 11, :unknown)
      ]
    end

    def build_link(vulnerability_id, merge_request_id, source, created_by_ai_workflow: false)
      Vulnerabilities::MergeRequestLink.new(vulnerability_id: vulnerability_id, merge_request_id: merge_request_id,
        source: source, created_by_ai_workflow: created_by_ai_workflow)
    end

    it 'returns sorted entries per vulnerability with the highest status per source' do
      expect(entries).to eq(
        1 => %w[ai_workflow:merged auto_remediation:created],
        2 => %w[unknown:created],
        3 => %w[ai_workflow:merged unknown:created]
      )
    end

    context 'when a link has a source this version does not know' do
      let(:links) { [build_link(1, 10, :ai_workflow), build_link(1, 11, nil), build_link(2, 11, nil)] }

      it 'skips the link' do
        expect(entries).to eq(1 => %w[ai_workflow:merged])
      end
    end

    context 'when there are no links' do
      let(:links) { [] }

      it { is_expected.to eq({}) }
    end
  end
end
