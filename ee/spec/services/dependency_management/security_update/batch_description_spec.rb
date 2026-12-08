# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::BatchDescription, feature_category: :dependency_management do
  using RSpec::Parameterized::TableSyntax

  describe DependencyManagement::SecurityUpdate::BatchDescription::Row do
    describe '#updated?' do
      where(:to, :failure_reason, :updated) do
        '1.6.1' | nil      | true
        nil     | nil      | false
        ''      | nil      | false
        '1.6.1' | 'failed' | false
      end

      with_them do
        it { expect(described_class.new(to: to, failure_reason: failure_reason).updated?).to be(updated) }
      end
    end

    describe '#reproposal?' do
      def closed(version: '1.16.3', closed_at: Time.utc(2026, 10, 20), reference: '!12')
        DependencyManagement::SecurityUpdate::BatchDescription::ClosedEarlier.new(version: version,
          merge_request_reference: reference, closed_at: closed_at)
      end

      it 'is true for an earlier proposal with a version, a closing date and a reference' do
        expect(described_class.new(closed_earlier: closed).reproposal?).to be(true)
      end

      it 'is false without an earlier proposal, its version, its closing date or its reference',
        :aggregate_failures do
        expect(described_class.new.reproposal?).to be(false)
        expect(described_class.new(closed_earlier: closed(version: nil)).reproposal?).to be(false)
        expect(described_class.new(closed_earlier: closed(closed_at: nil)).reproposal?).to be(false)
        expect(described_class.new(closed_earlier: closed(reference: '')).reproposal?).to be(false)
      end
    end

    describe '#update_type' do
      where(:from, :to, :type) do
        '1.6.0'    | '1.16.3'     | 'minor'
        '1.6.0'    | '1.6.1'      | 'patch'
        '1.6.0'    | '2.0.0'      | 'major'
        '7.1.3.2'  | '7.1.3.3'    | 'patch'
        '4.2.0.1'  | '4.3.0.0'    | 'minor'
        '2.13.2.1' | '2.14.0-rc1' | nil
        '1.6.0'    | nil          | nil
        'a1b2c3d'  | 'e4f5a6b'    | nil
      end

      with_them do
        it { expect(described_class.new(from: from, to: to).update_type).to eq(type) }
      end
    end
  end

  describe '.render' do
    let(:vulnerability) do
      described_class::Vulnerability.new(severity: 'critical', url: 'https://gitlab.example.com/v/551')
    end

    let(:closed) do
      described_class::ClosedEarlier.new(version: '1.16.3', merge_request_reference: '!12',
        closed_at: Time.utc(2026, 10, 20))
    end

    let(:rows) do
      [
        described_class::Row.new(package: 'smallvec', from: '1.6.0', to: '1.6.1', vulnerabilities: [vulnerability],
          closed_earlier: closed),
        described_class::Row.new(package: 'yaml|rust', from: '0.4.0', to: nil, vulnerabilities: [vulnerability],
          failure_reason: 'RuntimeError: Dependency not vulnerable!'),
        described_class::Row.new(package: 'regex', from: '', to: '', vulnerabilities: nil),
        described_class::Row.new(package: 'semver', from: '0.9.0', to: nil, vulnerabilities: [vulnerability],
          failure_reason: 'Dependabot::DependencyFileNotResolvable: semver >= 1 is incompatible with smallvec',
          failure_stage: 'file_update')
      ]
    end

    let(:files) { [DependencyManagement::SecurityUpdate::OutputParser::UpdatedFile.new(path: 'Cargo.lock')] }

    subject(:markdown) { described_class.render(lockfile_path: 'Cargo.lock', rows: rows, updated_files: files) }

    it 'renders one table row per dependency with the plain-language reason', :aggregate_failures do
      expect(markdown).to include('| Package | From | To | Type | Vulns | Status |')
      expect(markdown).to include(
        '| `smallvec` | `1.6.0` | `1.6.1` | patch | [critical](https://gitlab.example.com/v/551) | Updated |'
      )
      expect(markdown).to include(
        '| `yaml\\|rust` | `0.4.0` | - | - | [critical](https://gitlab.example.com/v/551) | ' \
          'Failed: The installed version is no longer affected by the advisory. |'
      )
    end

    it 'names the updated dependency a failed row conflicted with' do
      expect(markdown).to include(
        '| `semver` | `0.9.0` | - | - | [critical](https://gitlab.example.com/v/551) | ' \
          'Failed: Could not be updated together with `smallvec`. |'
      )
    end

    it 'never shows the raw reason', :aggregate_failures do
      expect(markdown).not_to include('Dependency not vulnerable!')
      expect(markdown).not_to include('is incompatible with')
    end

    it 'shows a row with blank versions and no failure as not updated, with no vulnerabilities' do
      expect(markdown).to include('| `regex` | - | - | - |  | Not updated |')
    end

    it 'lists the changed files' do
      expect(markdown).to include("- `Cargo.lock`\n")
    end

    it 'names the lockfile and the earlier closed proposal', :aggregate_failures do
      expect(markdown).to include('vulnerabilities in `Cargo.lock`, in one commit.')
      expect(markdown).to include('`smallvec`: An earlier proposal at `1.16.3` was closed on 2026-10-20 in !12.')
    end

    it 'leaves out an earlier proposal with no version or closing date' do
      closed = described_class::ClosedEarlier.new(version: nil, merge_request_reference: '!3', closed_at: nil)
      rows = [described_class::Row.new(package: 'regex', from: '1.0.0', to: '1.0.1', closed_earlier: closed)]

      expect(described_class.render(lockfile_path: 'Cargo.lock', rows: rows, updated_files: files))
        .not_to include('An earlier proposal')
    end
  end
end
