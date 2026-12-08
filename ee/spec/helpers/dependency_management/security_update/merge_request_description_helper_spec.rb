# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::MergeRequestDescriptionHelper, feature_category: :dependency_management do
  describe '#code_span' do
    it 'wraps plain text in a single-backtick code span' do
      expect(helper.code_span('My title 1')).to eq('`My title 1`')
    end

    it 'widens the fence so embedded backticks cannot break out' do
      expect(helper.code_span('a`b``c')).to eq('```a`b``c```')
    end

    it 'pads with a space when the value starts or ends with a backtick' do
      expect(helper.code_span('`x`')).to eq('`` `x` ``')
    end

    it 'collapses whitespace so a newline cannot break out of the span' do
      expect(helper.code_span("x\n\n## Injected Heading")).to eq('`x ## Injected Heading`')
    end

    it 'caps over-long backtick runs so the fence stays well below the renderer limit' do
      out = helper.code_span("x#{'`' * 100}y")

      expect(out.scan(/`+/).map(&:length).max).to be <= described_class::MAX_BACKTICK_RUN + 1
    end
  end

  describe '#table_cell' do
    it 'escapes a pipe inside the code span' do
      expect(helper.table_cell('a|b')).to eq('`a\\|b`')
    end
  end

  describe '#vulnerability_links' do
    it 'links each vulnerability by its severity' do
      vulnerability = DependencyManagement::SecurityUpdate::BatchDescription::Vulnerability
      vulnerabilities = [
        vulnerability.new(severity: 'critical', url: '/v/1'),
        vulnerability.new(severity: 'high', url: '/v/2')
      ]

      expect(helper.vulnerability_links(vulnerabilities)).to eq('[critical](/v/1), [high](/v/2)')
    end

    it 'is empty without vulnerabilities' do
      expect(helper.vulnerability_links(nil)).to eq('')
    end

    it 'links a single vulnerability passed without an array' do
      vulnerability = DependencyManagement::SecurityUpdate::BatchDescription::Vulnerability.new(severity: 'high',
        url: '/v/2')

      expect(helper.vulnerability_links(vulnerability)).to eq('[high](/v/2)')
    end
  end

  describe '#failure_text' do
    it 'gives the plain-language reason' do
      expect(helper.failure_text('Dependabot::PrivateSourceTimedOut: registry.example.com', stage: 'update_check',
        updated_names: [])).to eq('A private package registry did not respond in time.')
    end

    it 'keeps its own reason for a class that is no conflict, even at file_update' do
      expect(helper.failure_text('Dependabot::PrivateSourceTimedOut: registry.example.com', stage: 'file_update',
        updated_names: %w[puma])).to eq('A private package registry did not respond in time.')
    end

    it 'keeps the stale-advisory sentence at file_update' do
      expect(helper.failure_text('RuntimeError: Dependency not vulnerable!', stage: 'file_update',
        updated_names: %w[puma])).to eq('The installed version is no longer affected by the advisory.')
    end

    it 'names every updated dependency a conflict mentions, each in its table cell' do
      reason = 'Dependabot::DependencyFileNotResolvable: x is incompatible with puma and a|b`c'

      expect(helper.failure_text(reason, stage: 'file_update', updated_names: ['puma', 'a|b`c']))
        .to eq('Could not be updated together with `puma` and ``a\\|b`c``.')
    end

    it 'falls back to the batch when a conflict names no updated dependency' do
      reason = 'Dependabot::DependencyFileNotResolvable: version solving has failed'

      expect(helper.failure_text(reason, stage: 'file_update', updated_names: ['confc']))
        .to eq('Could not be updated together with the rest of this batch.')
    end

    it 'gives the generic text for a class the map does not know, even at file_update' do
      expect(helper.failure_text('Dependabot::SharedHelpers::HelperSubprocessFailed: exit 101',
        stage: 'file_update', updated_names: ['confc']))
        .to eq('The update could not be completed. The workload job log has the details.')
    end

    it 'names the dependency in a Cargo resolver conflict' do
      reason = 'Dependabot::SharedHelpers::HelperSubprocessFailed: error: failed to select a version for ' \
        '`confshared`. required by package `confb v1.1.0` ... previously selected package `confa v1.1.0`'

      expect(helper.failure_text(reason, stage: 'file_update', updated_names: %w[confa confc]))
        .to eq('Could not be updated together with `confa`.')
    end
  end
end
