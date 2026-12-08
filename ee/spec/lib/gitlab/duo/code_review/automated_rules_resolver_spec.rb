# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::CodeReview::AutomatedRulesResolver, feature_category: :dap_code_review do
  using RSpec::Parameterized::TableSyntax

  let(:user) { build_stubbed(:user) }
  let(:project) { build_stubbed(:project) }
  let(:target_branch) { 'master' }
  let(:source_branch) { 'feature' }
  let(:author) { instance_double(User, username: 'alice') }
  let(:merge_request) do
    instance_double(MergeRequest, target_branch: target_branch, source_branch: source_branch, author: author)
  end

  let(:patterns) { {} }
  let(:rules) { Gitlab::Duo::CodeReview::AutomatedRules.new(layer: nil, patterns: patterns) }
  let(:files) { [] }
  let(:template_project_resolver) { instance_double(Gitlab::Duo::TemplateProjectResolver) }

  before do
    allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).with(project).and_return(template_project_resolver)
    allow(template_project_resolver).to receive(:resolve)
      .with(an_instance_of(Gitlab::Duo::CodeReview::AutomatedRulesParser))
      .and_return(Gitlab::Duo::TemplateProjectResolver::Resolution.new(files: files, items: [rules]))
  end

  describe '#excluded?' do
    subject(:excluded) { described_class.new(project, user).excluded?(merge_request) }

    context 'without rules' do
      it { is_expected.to be(false) }
    end

    context 'when the rules apply to the merge request' do
      let(:patterns) { { 'target_branches' => ['master'] } }

      it { is_expected.to be(true) }
    end

    context 'when the rules do not apply to the merge request' do
      let(:patterns) { { 'target_branches' => ['develop'] } }

      it { is_expected.to be(false) }
    end

    context 'with an invalid rules file' do
      let(:template_project) { build_stubbed(:project) }
      let(:files) do
        [
          Gitlab::Duo::TemplateProjectResolver::SourceFile.new(
            layer: :group, project: template_project, ref: 'main', content: '', error: 'Invalid configuration format'
          ),
          Gitlab::Duo::TemplateProjectResolver::SourceFile.new(layer: :project, project: project, ref: 'main')
        ]
      end

      before do
        allow(Gitlab::AppJsonLogger).to receive(:warn)
      end

      it 'logs the invalid file' do
        excluded

        expect(Gitlab::AppJsonLogger).to have_received(:warn).once.with(
          a_hash_including(
            Labkit::Fields::CLASS_NAME => Gitlab::Duo::CodeReview::AutomatedRulesParser.name,
            'message' => 'Skipping invalid Duo Code Review exclusion rules file',
            Labkit::Fields::GL_PROJECT_ID => project.id,
            Labkit::Fields::ERROR_MESSAGE => 'Invalid configuration format',
            'file_project_id' => template_project.id,
            'layer' => :group
          )
        )
      end
    end

    context 'with a rules file in the project repository' do
      let_it_be(:project) do
        create(:project, :custom_repo, files: { '.gitlab/duo/mr-review-automated-rules.yaml' => <<~YAML })
          exclude:
            source_branches:
              - "renovate/*"
        YAML
      end

      before do
        allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).and_call_original
      end

      where(:source_branch, :expected) do
        'renovate/lodash' | true
        'feature'         | false
      end

      with_them do
        it { is_expected.to be(expected) }
      end
    end

    context 'when a template project is in more than one layer' do
      let_it_be(:group) { create(:group) }
      let_it_be(:subgroup) { create(:group, parent: group) }
      let_it_be(:release_template) { rules_project(group, 'release/*') }

      def rules_project(namespace, target_branch)
        create(:project, :custom_repo, group: namespace, files: {
          '.gitlab/duo/mr-review-automated-rules.yaml' => "exclude:\n  target_branches:\n    - \"#{target_branch}\"\n"
        })
      end

      before do
        allow(Gitlab::Duo::TemplateProjectResolver).to receive(:new).and_call_original
      end

      context 'when the instance and a group use the same template project' do
        let_it_be(:project) { create(:project, :empty_repo, group: subgroup) }

        before_all do
          create(:namespace_template_setting, namespace: group, duo_template_project: release_template)
          create(:namespace_template_setting, namespace: subgroup,
            duo_template_project: rules_project(subgroup, 'hotfix/*'))
        end

        before do
          stub_application_setting(duo_template_project: release_template)
        end

        where(:target_branch, :expected) do
          'release/1.2' | true
          'hotfix/fix'  | true
        end

        with_them do
          it { is_expected.to be(expected) }
        end
      end

      context 'when the project is the instance template project' do
        let(:project) { release_template }

        before_all do
          create(:namespace_template_setting, namespace: group, duo_template_project: rules_project(group, 'hotfix/*'))
        end

        before do
          stub_application_setting(duo_template_project: project)
        end

        where(:target_branch, :expected) do
          'release/1.2' | true
          'hotfix/fix'  | false
        end

        with_them do
          it { is_expected.to be(expected) }
        end
      end
    end
  end
end
