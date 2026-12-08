# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::Ci::Parsers::Sbom::Normalizer::PackageManager, feature_category: :dependency_management do
  using RSpec::Parameterized::TableSyntax

  describe '.for' do
    let(:recorded) { nil }

    subject(:package_manager) { described_class.for(purl_type: purl_type, recorded: recorded) }

    context 'when the SBOM records no package manager' do
      where(:purl_type, :expected) do
        'pypi'     | 'pip'
        'npm'      | 'npm'
        'maven'    | 'maven'
        'composer' | 'composer'
        'conan'    | 'conan'
        'gem'      | 'bundler'
        'golang'   | 'go'
        'nuget'    | 'nuget'
        'cargo'    | 'cargo'
        'pub'      | 'pub'
        'conda'    | 'conda'
        'swift'    | 'swift'
      end

      with_them do
        it 'gives the default of the package URL type' do
          expect(package_manager).to eq(expected)
        end
      end
    end

    context 'when the SBOM records no package manager and the package URL type has no default' do
      where(:purl_type) { ['apk', 'deb', 'rpm', 'cbl-mariner', 'wolfi', 'github', nil] }

      with_them do
        it { is_expected.to be_nil }
      end
    end

    context 'when the SBOM records a package manager' do
      let(:purl_type) { 'pypi' }
      let(:recorded) { 'poetry' }

      it 'gives the recorded one before the default of the package URL type' do
        expect(package_manager).to eq('poetry')
      end

      context 'when the package URL type has no default' do
        let(:purl_type) { 'apk' }
        let(:recorded) { 'apk' }

        it { is_expected.to eq('apk') }
      end
    end
  end
end
