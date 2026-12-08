# frozen_string_literal: true

require 'spec_helper'

RSpec.describe DependencyManagement::SecurityUpdate::FailureReason, feature_category: :dependency_management do
  using RSpec::Parameterized::TableSyntax

  describe '.text_for' do
    where(:reason, :text) do
      'Dependabot::DependencyFileNotResolvable: version solving has failed' |
        'The package manager could not resolve the dependencies with this update.'
      'Dependabot::PrivateSourceTimedOut: registry.example.com' |
        'A private package registry did not respond in time.'
      'RuntimeError: Dependency not vulnerable!' |
        'The installed version is no longer affected by the advisory.'
      'Updater::AdvisoryNotApplicable: no advisory covers 1.2.3' |
        'No advisory covers the installed version.'
      'Updater::SecurityFixExcludedByPolicy: 2.0.0' |
        'A fixed version exists, but the upgrade policy does not allow it.'
      'Updater::SecurityFixBlockedByRequirements: 2.0.0' |
        "A fixed version exists, but the project's version requirements do not allow it."
      'Updater::NoSecurityFixAvailable' |
        'No fixed version is available yet.'
      'Dependabot::SomethingNew: details' |
        'The update could not be completed. The workload job log has the details.'
      '' |
        'The update could not be completed. The workload job log has the details.'
    end

    with_them do
      it { expect(described_class.text_for(reason)).to eq(text) }
    end
  end

  describe '.conflict?' do
    where(:reason, :stage, :conflict) do
      'Dependabot::DependencyFileNotResolvable: x is incompatible with y'                   | 'file_update'  | true
      'Dependabot::SharedHelpers::HelperSubprocessFailed: failed to select a version for x' | 'file_update'  | true
      'Dependabot::SharedHelpers::HelperSubprocessFailed: failed to select a version for x' | 'update_check' | false
      'Dependabot::SharedHelpers::HelperSubprocessFailed: exit 101'                         | 'file_update'  | false
      'Dependabot::HelperSubprocessFailed: failed to select a version for x'                | 'file_update'  | false
      'Dependabot::PrivateSourceTimedOut: registry.example.com'                             | 'file_update'  | false
      'Dependabot::DependencyFileNotResolvable: x is incompatible with y'                   | 'update_check' | false
      'RuntimeError: Dependency not vulnerable!'                                            | 'file_update'  | false
    end

    with_them do
      it { expect(described_class.conflict?(reason, stage: stage)).to be(conflict) }
    end
  end

  describe '.conflicting_names' do
    where(:reason, :updated_names, :names) do
      'confb >= 1.1.0 is incompatible with confa >= 1.1.0' | %w[confa confc]        | %w[confa]
      'confb >= 1.1.0 is incompatible with confa >= 1.1.0' | %w[conf confa]         | %w[confa]
      'rack >= 3 is incompatible with puma and sinatra'    | %w[puma rails sinatra] | %w[puma sinatra]
      'rack >= 3 conflicts with PyYAML 6.0'                | %w[pyyaml]             | %w[pyyaml]
      'rack >= 3 is incompatible with puma.'               | %w[puma]               | %w[puma]
      'rack >= 3 is incompatible with puma.rb'             | %w[puma]               | []
      'confb requires @babel/core and golang.org/x/net'    | %w[core net golang.org] | []
      'confb requires @babel/core'                         | %w[@babel/core]        | %w[@babel/core]
      'confb is incompatible with syn'                     | %w[syn syn SYN]        | %w[syn]
      'confb is incompatible with syn'                     | ['', 'syn']            | %w[syn]
      'version solving has failed'                         | %w[dependabot x]       | []
    end

    with_them do
      it { expect(described_class.conflicting_names("Dependabot::X: #{reason}", updated_names)).to eq(names) }
    end
  end
end
