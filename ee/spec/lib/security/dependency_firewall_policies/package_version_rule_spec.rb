# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::DependencyFirewallPolicies::PackageVersionRule, feature_category: :dependency_firewall do
  let(:denied_rule) do
    {
      type: "package_version",
      denied: [{ name: 'lodash', version: '4.17.20' }]
    }
  end

  let(:license_rule) do
    {
      type: "license",
      denied: [{ name: 'MIT' }],
      allowed: [],
      exceptions: []
    }
  end

  describe '#evaluate' do
    let(:rule) { denied_rule }

    subject { described_class.new(rule).evaluate(package) }

    context 'when rule is not a package_version rule' do
      let(:rule) { license_rule }
      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to be_nil }
    end

    context 'when the package name and version match the denied entry' do
      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :denied, reason: :evaluation }) }
    end

    context 'when the package name matches but the version does not' do
      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.21' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when the package name does not match' do
      let(:package) { { name: 'express', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when the package has no version' do
      let(:package) { { name: 'lodash', purl_type: 'npm', version: nil } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when the package purl_type differs from the rule entry' do
      let(:package) { { name: 'lodash', purl_type: 'pypi', version: '4.17.20' } }

      it { is_expected.to eq({ action: :denied, reason: :evaluation }) }
    end

    context 'when the rule has several denied entries' do
      let(:rule) do
        {
          type: "package_version",
          denied: [{ name: 'express', version: '4.0.0' }, { name: 'lodash', version: '4.17.20' }]
        }
      end

      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :denied, reason: :evaluation }) }
    end

    context 'when the matching denied entry has a reason and a reference link' do
      let(:rule) do
        {
          type: "package_version",
          denied: [
            { name: 'lodash', version: '4.17.20', reason: 'CVE-123', reference_link: 'https://example.com/CVE-123' }
          ]
        }
      end

      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it 'returns only the reason in the details' do
        is_expected.to eq({ action: :denied, reason: :evaluation, details: { reason: 'CVE-123' } })
      end
    end

    context 'when several denied entries each have their own reason' do
      let(:rule) do
        {
          type: "package_version",
          denied: [
            { name: 'lodash', version: '4.17.20', reason: 'CVE-123' },
            { name: 'redis', version: '4.35.09', reason: 'CVE-321' }
          ]
        }
      end

      let(:package) { { name: 'redis', purl_type: 'npm', version: '4.35.09' } }

      it 'returns the reason of the matching entry' do
        is_expected.to eq({ action: :denied, reason: :evaluation, details: { reason: 'CVE-321' } })
      end
    end

    context 'when the version differs from the entry that has a reason' do
      let(:rule) do
        {
          type: "package_version",
          denied: [{ name: 'lodash', version: '4.17.20', reason: 'CVE-123' }]
        }
      end

      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.21' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when the rule has no denied entries' do
      let(:rule) { { type: "package_version" } }
      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when the denied entry is a version range' do
      using RSpec::Parameterized::TableSyntax

      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: range }] } }
      let(:package) { { name: 'lib', purl_type: purl_type, version: version } }

      where(:purl_type, :range, :version, :action) do
        'npm'      | '>=1.0.0 <1.4.2'      | '1.2.3'           | :denied
        'npm'      | '>=1.0.0 <1.4.2'      | '1.4.2'           | :allowed
        'npm'      | '>=1.0.0 <1.4.2'      | '0.9.0'           | :allowed
        'npm'      | '>= 1.0.0  <1.4.2'    | '1.0.0'           | :denied
        'npm'      | '>= 1.0.0  < 1.4.2'   | '1.4.2'           | :allowed
        'npm'      | ">=\t1.0.0 <  1.4.2"  | '1.4.2'           | :allowed
        'npm'      | '=1.2.3'              | '1.2.3'           | :denied
        'npm'      | '=1.2.3'              | '1.2.4'           | :allowed
        'npm'      | '>1.0.0'              | '1.0.0'           | :allowed
        'npm'      | '>1.0.0'              | '1.0.1'           | :denied
        'npm'      | '<=1.4.2'             | '1.4.2'           | :denied
        'npm'      | '<=1.4.2'             | '1.4.3'           | :allowed
        'npm'      | '>=1.0.0 <2.0.0'      | '1.5.0-beta.1'    | :denied
        'npm'      | '>=1.0.0 <2.0.0'      | '2.0.0-rc.1'      | :denied
        'npm'      | '>=1.0.0 <2.0.0'      | '1.0.0-rc.1'      | :allowed
        'npm'      | '>=1.0.0 <2.0.0'      | '1.5.0+build.5'   | :denied
        'pypi'     | '>=1.0 <2.18'         | '2.17.9'          | :denied
        'pypi'     | '>=1.0 <2.18'         | '2.18.0'          | :allowed
        'npm'      | '>=1.0.2, <=1.0.5'    | '1.0.3'           | :denied
        'npm'      | '>=1.0.2,<=1.0.5'     | '1.0.6'           | :allowed
        'npm'      | '>=1.0.2 , <=1.0.5'   | '1.0.1'           | :allowed
        'pypi'     | '>=1.0, <2.18'        | '2.18.0'          | :allowed
        'maven'    | '>=1.0.0,<2.0.0'      | '2.0.0'           | :allowed
        'maven'    | '>=1.0.0 <1.4.2'      | '1.2.3'           | :denied
        'maven'    | '>=1.0.0 <1.4.2'      | '1.0.0-SNAPSHOT'  | :allowed
        'maven'    | '>=1.0.0 <2.0.0'      | '1.5.0.RELEASE'   | :denied
        'maven'    | '=1.0'                | '1.0.0'           | :denied
        'pypi'     | '=1.0'                | '1.0.0'           | :denied
        'nuget'    | '<2.0.0'              | '1.5.0'           | :denied
        'gem'      | '>1.0.0 <=1.4.2'      | '1.4.2'           | :denied
        'gem'      | '<v3.0.0'             | '2.0.0'           | :denied
        'gem'      | '<v3.0.0'             | '3.1.0'           | :allowed
        'golang'   | '>=v1.2.0 <v2.0.0'    | 'v1.5.0'          | :denied
        'golang'   | '>=v1.2.0 <v2.0.0'    | 'v2.1.0'          | :allowed
        'composer' | '<2.0.0'              | '1.0.0'           | :denied
        'composer' | '<2.0.0'              | '2.0.0'           | :allowed
      end

      with_them do
        it { is_expected.to eq({ action: action, reason: :evaluation }) }
      end
    end

    context 'when the denied entry is a version wildcard' do
      using RSpec::Parameterized::TableSyntax

      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: wildcard }] } }
      let(:package) { { name: 'lib', purl_type: purl_type, version: version } }

      where(:purl_type, :wildcard, :version, :action) do
        'npm'     | '*'     | '4.17.20'                            | :denied
        'npm'     | '*'     | '1.x'                                | :denied
        'npm'     | '1.*'   | '1'                                  | :denied
        'npm'     | '1.*'   | '1.0.0'                              | :denied
        'npm'     | '1.*'   | '1.2.3'                              | :denied
        'npm'     | '1.*'   | '1.0.0-beta'                         | :denied
        'npm'     | '1.*'   | '10.0.0'                             | :allowed
        'npm'     | '1.*'   | '2.0.0'                              | :allowed
        'npm'     | '1.3.*' | '1.3'                                | :denied
        'npm'     | '1.3.*' | '1.3.5-rc1'                          | :denied
        'npm'     | '1.3.*' | '1.30.0'                             | :allowed
        'npm'     | '1.3.*' | '1.3-rc1'                            | :allowed
        'maven'   | '1.*'   | '1.5.0.RELEASE'                      | :denied
        'pypi'    | '1.3.*' | '1.3rc1'                             | :allowed
        'golang'  | '1.*'   | 'v1.2.3'                             | :denied
        'golang'  | '1.*'   | 'v10.0.0'                            | :allowed
        'golang'  | 'v1.*'  | 'v1.2.3'                             | :denied
        'golang'  | 'v1.*'  | '1.2.3'                              | :denied
        'golang'  | '1.*'   | 'v1.0.0+incompatible'                | :denied
        'golang'  | '0.*'   | 'v0.0.0-20210101000000-abcdef123456' | :denied
        'npm'     | '1.*'   | 'vendor-1.0.0'                       | :allowed
        'generic' | '1.*'   | '1.2.3'                              | :denied
      end

      with_them do
        it { is_expected.to eq({ action: action, reason: :evaluation }) }
      end

      context 'when the package has no version' do
        let(:purl_type) { 'npm' }

        where(:wildcard, :version, :action) do
          '*'   | nil | :denied
          '*'   | ''  | :denied
          '1.*' | nil | :allowed
          '1.*' | ''  | :allowed
        end

        with_them do
          it { is_expected.to eq({ action: action, reason: :evaluation }) }
        end
      end

      context 'when the package version is not concrete' do
        let(:purl_type) { 'npm' }
        let(:wildcard) { '2.*' }

        where(:version) { ['1.x', '1.*', '1.0.0 2.0.0', '1.0.0,2.0.0'] }

        with_them do
          it 'fails closed' do
            is_expected.to eq({ action: :denied, reason: :evaluation })
          end
        end
      end

      context 'when a stored wildcard entry is malformed' do
        let(:purl_type) { 'npm' }
        let(:version) { '9.9.9' }

        where(:wildcard) { ['1.*.3', '1.3*', '*.3', '1..*', '1.x.*', '**', '.*', 'v*', 'vendor.*', ' 1.*', '>=1.*'] }

        with_them do
          it 'fails closed' do
            is_expected.to eq({ action: :denied, reason: :evaluation })
          end
        end
      end
    end

    context 'when an exact Maven version is newer than the denied entry' do
      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: '1.2.3' }] } }
      let(:package) { { name: 'lib', purl_type: 'maven', version: '1.4.2' } }

      it 'does not treat the entry as a minimum version' do
        is_expected.to eq({ action: :allowed, reason: :evaluation })
      end
    end

    context 'when several entries name the same package' do
      using RSpec::Parameterized::TableSyntax

      let(:rule) { { type: "package_version", denied: entries } }
      let(:package) { { name: 'lib', purl_type: 'npm', version: version } }

      where(:entries, :version, :action) do
        [{ name: 'lib', version: '<1.0.0' }, { name: 'lib', version: '>=2.0.0' }] | '0.5.0' | :denied
        [{ name: 'lib', version: '<1.0.0' }, { name: 'lib', version: '>=2.0.0' }] | '1.5.0' | :allowed
        [{ name: 'lib', version: '<1.0.0' }, { name: 'lib', version: '>=2.0.0' }] | '2.1.0' | :denied
        [{ name: 'lib', version: '1.5.0' }, { name: 'lib', version: '>=2.0.0' }]  | '1.5.0' | :denied
        [{ name: 'lib', version: '1.5.0' }, { name: 'lib', version: '>=2.0.0' }]  | '1.6.0' | :allowed
        [{ name: 'lib', version: '1.5.0' }, { name: 'lib', version: '>=2.0.0' }]  | '2.0.0' | :denied
        [{ name: 'lib', version: '<1.0.0' }, { name: 'lib', version: '2.*' }]     | '2.5.0' | :denied
        [{ name: 'lib', version: '<1.0.0' }, { name: 'lib', version: '2.*' }]     | '3.0.0' | :allowed
      end

      with_them do
        it { is_expected.to eq({ action: action, reason: :evaluation }) }
      end
    end

    context 'when a stored wildcard range is checked against a Maven package' do
      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: '=1.x' }] } }
      let(:package) { { name: 'lib', purl_type: 'maven', version: '1.5.0' } }

      it 'fails closed' do
        is_expected.to eq({ action: :denied, reason: :evaluation })
      end
    end

    context 'when a stored range can never match' do
      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: '>2.0.0 <1.0.0' }] } }
      let(:package) { { name: 'lib', purl_type: 'npm', version: '1.5.0' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when a range entry names a different package' do
      let(:rule) { { type: "package_version", denied: [{ name: 'lodash', version: '>=1.0.0' }] } }
      let(:package) { { name: 'express', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
    end

    context 'when a range entry has a reason' do
      let(:rule) do
        { type: "package_version", denied: [{ name: 'lodash', version: '<4.17.21', reason: 'CVE-123' }] }
      end

      let(:package) { { name: 'lodash', purl_type: 'npm', version: '4.17.20' } }

      it { is_expected.to eq({ action: :denied, reason: :evaluation, details: { reason: 'CVE-123' } }) }
    end

    context 'when the package version cannot be compared with a range entry' do
      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: '<3.0.0' }] } }

      context 'when the version is invalid for the package type' do
        let(:package) { { name: 'lib', purl_type: 'npm', version: '2.0.0.RELEASE' } }

        it 'fails closed' do
          is_expected.to eq({ action: :denied, reason: :evaluation })
        end
      end

      context 'when the package type has no version ordering' do
        let(:package) { { name: 'lib', purl_type: 'generic', version: '1.0.0' } }

        it 'fails closed' do
          is_expected.to eq({ action: :denied, reason: :evaluation })
        end
      end

      context 'when the version is a wildcard' do
        using RSpec::Parameterized::TableSyntax

        let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: range }] } }
        let(:package) { { name: 'lib', purl_type: purl_type, version: version } }

        where(:purl_type, :range, :version) do
          'npm'    | '>=4.0.0 <4.17.21' | '4.17.x'
          'npm'    | '>=4.0.0 <4.17.21' | '4.x'
          'npm'    | '>=4.0.0 <4.17.21' | '.x'
          'pypi'   | '<2.18'            | '2.x'
          'golang' | '>=v1.0.0'         | 'v1.x'
        end

        with_them do
          it 'fails closed' do
            is_expected.to eq({ action: :denied, reason: :evaluation })
          end
        end
      end

      context 'when the version contains a constraint' do
        let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: '>=1.0.0 <2.0.0' }] } }
        let(:package) { { name: 'lib', purl_type: 'npm', version: '1.5.0 >99.0.0' } }

        it 'fails closed' do
          is_expected.to eq({ action: :denied, reason: :evaluation })
        end
      end

      context 'when the package has no version' do
        using RSpec::Parameterized::TableSyntax

        let(:package) { { name: 'lib', purl_type: 'npm', version: version } }

        where(:version) { [nil, ''] }

        with_them do
          it { is_expected.to eq({ action: :allowed, reason: :evaluation }) }
        end
      end
    end

    context 'when a stored range entry is malformed' do
      using RSpec::Parameterized::TableSyntax

      let(:rule) { { type: "package_version", denied: [{ name: 'lib', version: range }] } }
      let(:package) { { name: 'lib', purl_type: 'npm', version: '1.6.0' } }

      where(:range) do
        ['<=', '==', '>=1.0.0 !=1.5.0', '>=1.0.0 && <1.5.0', '>=1.0.0 ||', '<1.0.0 || >=1.5.0',
          '=1.x', '>=1.X.0 <2.0.0', '=x', '>=1.0.0,', '>=1.0.0,,<1.5.0', '=1.x,<2.0.0']
      end

      with_them do
        it 'fails closed' do
          is_expected.to eq({ action: :denied, reason: :evaluation })
        end
      end
    end
  end

  describe '.range?' do
    using RSpec::Parameterized::TableSyntax

    where(:version, :range) do
      '4.17.20'        | false
      'v1.2.3'         | false
      '^1.2.0'         | false
      '1.0.0 || 2.0.0' | false
      '>=1.0.0'        | true
      ' <2.0.0'        | true
      '=1.2.3'         | true
    end

    with_them do
      it { expect(described_class.range?(version)).to be(range) }
    end
  end

  describe '.wildcard?' do
    using RSpec::Parameterized::TableSyntax

    where(:version, :wildcard) do
      '4.17.20' | false
      '1.x'     | false
      '*'       | true
      '1.*'     | true
      '1.*.3'   | true
    end

    with_them do
      it { expect(described_class.wildcard?(version)).to be(wildcard) }
    end
  end

  describe '.valid_wildcard?' do
    using RSpec::Parameterized::TableSyntax

    where(:version, :valid) do
      '*'          | true
      '1.*'        | true
      '1.3.*'      | true
      'v1.*'       | true
      '1.0.0-rc.*' | true
      '1.*.3'      | false
      '1.3*'       | false
      '*.3'        | false
      '1..*'       | false
      '1.x.*'      | false
      '**'         | false
      '.*'         | false
      'v*'         | false
      'vendor.*'   | false
      ' 1.*'       | false
      '1.* '       | false
      '1,2.*'      | false
      '>=1.*'      | false
    end

    with_them do
      it { expect(described_class.valid_wildcard?(version)).to be(valid) }
    end
  end
end
