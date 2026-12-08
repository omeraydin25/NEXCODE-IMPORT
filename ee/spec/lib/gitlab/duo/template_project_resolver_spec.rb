# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Duo::TemplateProjectResolver, feature_category: :dap_code_review do
  let_it_be(:root_group) { create(:group) }
  let_it_be(:middle_group) { create(:group, parent: root_group) }
  let_it_be(:leaf_group) { create(:group, parent: middle_group) }
  let_it_be(:project) { create(:project, group: leaf_group) }

  let_it_be(:root_template) { create(:project, group: root_group) }
  let_it_be(:leaf_template) { create(:project, group: leaf_group) }
  let_it_be(:instance_template) { create(:project) }

  let(:saas) { false }

  subject(:resolver) { described_class.new(project) }

  before_all do
    create(:namespace_template_setting, namespace: root_group, duo_template_project: root_template)
    create(:namespace_template_setting, namespace: leaf_group, duo_template_project: leaf_template)
  end

  before do
    allow(::Gitlab::Saas).to receive(:feature_available?).and_call_original
    allow(::Gitlab::Saas).to receive(:feature_available?).with(:gitlab_com_subscriptions).and_return(saas)
    stub_application_setting(duo_template_project: instance_template)
  end

  def layer_pairs(layers)
    layers.map { |layer| [layer.type, layer.project] }
  end

  describe '#layers' do
    it 'returns the instance, group template projects root first, and the project' do
      expect(layer_pairs(resolver.layers)).to eq([
        [:instance, instance_template],
        [:group, root_template],
        [:group, leaf_template],
        [:project, project]
      ])
    end

    context 'when on SaaS' do
      let(:saas) { true }

      it 'skips the instance layer' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:group, root_template],
          [:group, leaf_template],
          [:project, project]
        ])
      end
    end

    context 'when the instance has no template project' do
      before do
        stub_application_setting(duo_template_project: nil)
      end

      it 'skips the instance layer' do
        expect(resolver.layers.map(&:type)).to eq(%i[group group project])
      end
    end

    context 'when two groups that are not next to each other use the same template project' do
      before do
        middle_group.create_namespace_template_setting!(duo_template_project: leaf_template)
        leaf_group.reload.namespace_template_setting.update!(duo_template_project: root_template)
      end

      it 'returns the template project once, in the narrowest group layer' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:instance, instance_template],
          [:group, leaf_template],
          [:group, root_template],
          [:project, project]
        ])
      end
    end

    context 'when the instance template project is also a group template project' do
      before do
        stub_application_setting(duo_template_project: root_template)
      end

      it 'returns it once, in the group layer' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:group, root_template],
          [:group, leaf_template],
          [:project, project]
        ])
      end
    end

    context 'when the project is also a group template project' do
      before do
        middle_group.create_namespace_template_setting!(duo_template_project: project)
      end

      it 'returns it once, in the project layer' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:instance, instance_template],
          [:group, root_template],
          [:group, leaf_template],
          [:project, project]
        ])
      end
    end

    context 'when the project is also the instance template project' do
      before do
        stub_application_setting(duo_template_project: project)
      end

      it 'returns it once, in the project layer' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:group, root_template],
          [:group, leaf_template],
          [:project, project]
        ])
      end
    end

    context 'when the project is in a user namespace' do
      let(:project) { build_stubbed(:project, namespace: build_stubbed(:user_namespace)) }

      it 'returns the instance and project layers' do
        expect(layer_pairs(resolver.layers)).to eq([
          [:instance, instance_template],
          [:project, project]
        ])
      end
    end
  end

  describe '#resolve' do
    let(:file_path) { '.gitlab/duo/example.yaml' }
    let(:pin_commit) { false }
    let(:parser) do
      instance_double(Gitlab::Duo::TemplateProjectFileParser, file_path: file_path, pin_commit?: pin_commit)
    end

    let(:group_layer_project) { create(:project, :empty_repo) }
    let(:project_layer_project) { create(:project, :empty_repo) }

    subject(:resolution) { resolver.resolve(parser) }

    before do
      allow(resolver).to receive(:layers).and_return([
        described_class::Layer.new(type: :group, project: group_layer_project),
        described_class::Layer.new(type: :project, project: project_layer_project)
      ])
      allow(parser).to receive(:parse) { |file| file.content.split }
      allow(parser).to receive(:merge) { |items| items }
    end

    def commit_file(target_project, content)
      target_project.repository.create_file(
        target_project.creator, file_path, content,
        message: 'Add file', branch_name: target_project.default_branch_or_main
      )
    end

    context 'with a file on every layer' do
      let!(:group_commit_sha) { commit_file(group_layer_project, 'group-a group-b') }
      let!(:project_commit_sha) { commit_file(project_layer_project, 'project-a') }

      it 'returns the parsed items of every layer in order' do
        expect(resolution.items).to eq(%w[group-a group-b project-a])
      end

      it 'returns the items the parser merges' do
        allow(parser).to receive(:merge).with(%w[group-a group-b project-a]).and_return(%w[group-a])

        expect(resolution.items).to eq(%w[group-a])
      end

      it 'returns the files read from the default branch, without a commit SHA', :aggregate_failures do
        expect(resolution.files).to contain_exactly(
          have_attributes(
            layer: :group, project: group_layer_project, ref: group_layer_project.default_branch_or_main,
            content: 'group-a group-b'
          ),
          have_attributes(
            layer: :project, project: project_layer_project, ref: project_layer_project.default_branch_or_main,
            content: 'project-a'
          )
        )
        expect(resolution.files).to all(have_attributes(commit_sha: nil, error: nil))
      end

      context 'when the parser pins the commit' do
        let(:pin_commit) { true }

        it 'returns the commit SHA each file was read at' do
          expect(resolution.files.map { |file| [file.layer, file.commit_sha] }).to eq([
            [:group, group_commit_sha],
            [:project, project_commit_sha]
          ])
        end
      end
    end

    context 'when a layer has no file' do
      before do
        commit_file(project_layer_project, 'project-a')
      end

      it 'skips the layer', :aggregate_failures do
        expect(resolution.items).to eq(%w[project-a])
        expect(resolution.files.map(&:layer)).to eq([:project])
      end
    end

    context 'when a layer has an empty repository' do
      let(:pin_commit) { true }

      before do
        commit_file(project_layer_project, 'project-a')
      end

      it 'skips the layer' do
        expect(resolution.files.map(&:layer)).to eq([:project])
      end
    end

    context 'when parsing a file raises' do
      let(:error) { StandardError.new('broken file') }

      before do
        commit_file(group_layer_project, 'group-a')
        commit_file(project_layer_project, 'project-a')

        allow(parser).to receive(:parse) do |file|
          raise error if file.layer == :group

          file.content.split
        end
      end

      it 'tracks the error, keeps the other layers, and still returns the file', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, project_id: group_layer_project.id, type: :group)

        expect(resolution.items).to eq(%w[project-a])
        expect(resolution.files.map(&:layer)).to eq(%i[group project])
      end

      context 'when the file content is invalid' do
        let(:error) { Gitlab::Duo::TemplateProjectFileParser::ParseError.new("'areas' must be a list") }

        it 'records the error on the file instead of tracking it', :aggregate_failures do
          expect(Gitlab::ErrorTracking).not_to receive(:track_exception)

          expect(resolution.items).to eq(%w[project-a])
          expect(resolution.files.map { |file| [file.layer, file.error] }).to eq([
            [:group, "'areas' must be a list"],
            [:project, nil]
          ])
        end
      end
    end

    context 'when reading a file raises' do
      let(:error) { Gitlab::Git::CommandError.new('gitaly unavailable') }

      before do
        commit_file(project_layer_project, 'project-a')
        allow(group_layer_project.repository).to receive(:blob_data_at).and_raise(error)
      end

      it 'tracks the error and keeps the other layers', :aggregate_failures do
        expect(Gitlab::ErrorTracking).to receive(:track_exception)
          .with(error, project_id: group_layer_project.id, type: :group)

        expect(resolution.items).to eq(%w[project-a])
      end
    end
  end
end
