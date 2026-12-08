# frozen_string_literal: true

require 'fast_spec_helper'

RSpec.describe Gitlab::SPDX::PolicyLicenseMatching, feature_category: :software_composition_analysis do
  using RSpec::Parameterized::TableSyntax

  let(:host_class) do
    Class.new do
      include Gitlab::SPDX::ExpressionParsing
      include Gitlab::SPDX::PolicyLicenseMatching

      def allowed?(expression, names)
        evaluate(parse_expression(expression).node, names)
      end

      def violates?(expression, names)
        evaluate_violation(parse_expression(expression).node, names)
      end

      def node_allowed?(node, names)
        evaluate(node, names)
      end
    end
  end

  let(:matcher) { host_class.new }
  let(:catalogue) do
    [
      Gitlab::SPDX::License.new(id: 'MIT', name: 'MIT License'),
      Gitlab::SPDX::License.new(id: 'Apache-2.0', name: 'Apache License 2.0'),
      Gitlab::SPDX::License.new(id: 'GPL-2.0-only', name: 'GNU General Public License v2.0 only'),
      Gitlab::SPDX::License.new(id: 'GPL-3.0-only', name: 'GNU General Public License v3.0 only')
    ]
  end

  before do
    allow(Gitlab::SPDX::Catalogue).to receive(:latest_active_licenses).and_return(catalogue)
  end

  describe 'allow-list evaluation' do
    let(:allowed_names) { ['MIT License', 'Apache License 2.0', 'LGPL-2.0+', 'LicenseRef-*'] }

    where(:expression, :allowed) do
      'MIT'                                       | true
      'MIT License'                               | true
      'GPL-3.0-only'                              | false
      'MIT OR GPL-3.0-only'                       | true
      'MIT AND GPL-3.0-only'                      | false
      'MIT and Apache-2.0'                        | true
      '(MIT OR GPL-3.0-only) AND Apache-2.0'      | true
      '(MIT OR GPL-3.0-only) AND GPL-2.0-only'    | false
      'MIT+'                                      | true
      'GPL-2.0-only+'                             | false
      'LGPL-2.1'                                  | true
      'LGPL-1.0'                                  | false
      'LicenseRef-acme-commercial'                | true
      'licenseref-acme-commercial'                | true
      'DocumentRef-acme'                          | false
      'GPL-2.0-only WITH Classpath-exception-2.0' | false
      'MIT AND'                                   | false
    end

    with_them do
      it { expect(matcher.allowed?(expression, allowed_names)).to be(allowed) }
    end

    it 'matches a WITH expression listed verbatim' do
      names = ['GPL-2.0-only WITH Classpath-exception-2.0']

      expect(matcher.allowed?('GPL-2.0-only WITH Classpath-exception-2.0', names)).to be(true)
    end

    it 'does not match an SPDX ID listed in place of a license name' do
      expect(matcher.allowed?('MIT', ['MIT'])).to be(false)
    end

    it 'matches a node of any other type by its exact value', :aggregate_failures do
      node = Gitlab::SPDX::ExpressionParser::Node.new(type: :other, value: 'MIT', children: [])

      expect(matcher.node_allowed?(node, ['MIT'])).to be(true)
      expect(matcher.node_allowed?(node, ['MIT License'])).to be(false)
    end
  end

  describe 'deny-list evaluation' do
    let(:denied_names) { ['GNU General Public License v3.0 only'] }

    where(:expression, :violates) do
      'GPL-3.0-only'                              | true
      'MIT'                                       | false
      'MIT OR GPL-3.0-only'                       | false
      'GPL-3.0-only OR GPL-3.0-only'              | true
      'MIT AND GPL-3.0-only'                      | true
      'GPL-3.0-only WITH Classpath-exception-2.0' | true
      '(MIT OR Apache-2.0) AND GPL-3.0-only'      | true
    end

    with_them do
      it { expect(matcher.violates?(expression, denied_names)).to be(violates) }
    end
  end

  it 'loads the SPDX catalogue once per instance' do
    expect(Gitlab::SPDX::Catalogue).to receive(:latest_active_licenses).once.and_return(catalogue)

    matcher.allowed?('MIT AND Apache-2.0', ['MIT License', 'Apache License 2.0'])
    matcher.violates?('GPL-3.0-only', ['GNU General Public License v3.0 only'])
  end
end
