# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::AutomatedRulesParser, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:project) { build_stubbed(:project) }

  subject(:parser) { described_class.new }

  def source_file(content, layer: :project)
    Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
      layer: layer, project: project, ref: 'main', commit_sha: nil, content: content
    )
  end

  def rules(layer, patterns)
    Gitlab::Duo::CodeReview::AutomatedRules.new(layer: layer, patterns: patterns)
  end

  it 'reads the exclusion rules file at the default branch', :aggregate_failures do
    expect(parser.file_path).to eq('.gitlab/duo/mr-review-automated-rules.yaml')
    expect(parser.pin_commit?).to be(false)
    expect(parser.invalid_file_message).to eq('Skipping invalid Duo Code Review exclusion rules file')
  end

  describe '#parse' do
    subject(:parsed) { parser.parse(source_file(content, layer: :group)) }

    context 'with rules for every category' do
      let(:content) do
        <<~YAML
          exclude:
            target_branches:
              - "release/*"
            source_branches: renovate/*
            authors:
              - 123
              - foo:
                  bar: baz
              - "*-bot"
        YAML
      end

      it 'returns the string patterns of each category with the layer of the file' do
        expect(parsed).to contain_exactly(
          have_attributes(
            layer: :group,
            patterns: {
              'target_branches' => ['release/*'],
              'source_branches' => ['renovate/*'],
              'authors' => ['123', '*-bot']
            }
          )
        )
      end
    end

    context 'without usable rules' do
      where(:content) do
        [
          "foo: bar\n",
          "exclude:\n  target_branches:\n",
          "exclude: []\n",
          "exclude: true\n",
          "exclude:\n  target_branches:\n    foo: bar\n",
          "exclude:\n  unknown:\n    - foo\n"
        ]
      end

      with_them do
        it 'returns no patterns' do
          expect(parsed).to contain_exactly(have_attributes(patterns: {}))
        end
      end
    end

    context 'with an invalid file' do
      where(:content, :message) do
        'not a hash' | 'Invalid configuration format'
        'a: [1'      | /did not find expected ',' or '\]'/
      end

      with_them do
        it 'raises a parse error' do
          expect { parsed }.to raise_error(described_class::ParseError, message)
        end
      end
    end
  end

  describe '#merge' do
    subject(:merged) { parser.merge(items) }

    context 'with no files' do
      let(:items) { [] }

      it { is_expected.to contain_exactly(have_attributes(layer: nil, patterns: {})) }
    end

    context 'with rules at every layer' do
      let(:items) do
        [
          rules(:instance, { 'target_branches' => ['instance-branch'], 'source_branches' => ['instance-source'] }),
          rules(:group, { 'target_branches' => ['root-branch'] }),
          rules(:group, { 'target_branches' => ['subgroup-branch'], 'authors' => ['group-author'] }),
          rules(:project, { 'authors' => ['project-author'] })
        ]
      end

      it 'combines the groups and lets each narrower layer replace a category' do
        expect(merged).to contain_exactly(
          have_attributes(
            layer: nil,
            patterns: {
              'target_branches' => %w[root-branch subgroup-branch],
              'source_branches' => ['instance-source'],
              'authors' => ['project-author']
            }
          )
        )
      end
    end
  end
end
