# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::UrlBuilder, feature_category: :team_planning do
  subject(:url_builder) { described_class }

  describe '.build' do
    using RSpec::Parameterized::TableSyntax

    before do
      stub_licensed_features(okrs: true)
    end

    where(:factory, :path_generator) do
      :epic                             | ->(work_item) { "/groups/#{work_item.group.full_path}/-/epics/#{work_item.iid}" }
      [:work_item, :epic]               | ->(work_item) { "/#{work_item.project.full_path}/-/work_items/#{work_item.iid}" }
      [:work_item, :epic, :group_level] | ->(work_item) { "/groups/#{work_item.namespace.full_path}/-/work_items/#{work_item.iid}" }

      [:issue, :objective]              | ->(work_item) { "/#{work_item.project.full_path}/-/work_items/#{work_item.iid}" }
      [:issue, :key_result]             | ->(work_item) { "/#{work_item.project.full_path}/-/work_items/#{work_item.iid}" }

      :note_on_epic          | ->(note) { "/groups/#{note.noteable.group.full_path}/-/work_items/#{note.noteable.iid}#note_#{note.id}" }
      :note_on_vulnerability | ->(note) { "/#{note.project.full_path}/-/security/vulnerabilities/#{note.noteable.id}#note_#{note.id}" }

      :epic_board            | ->(epic_board)    { "/groups/#{epic_board.group.full_path}/-/epic_boards/#{epic_board.id}" }
      :vulnerability         | ->(vulnerability) { "/#{vulnerability.project.full_path}/-/security/vulnerabilities/#{vulnerability.id}" }

      :project_compliance_violation | ->(violation) { "/#{violation.project.full_path}/-/security/compliance_violations/#{violation.id}" }

      :group_wiki | ->(wiki) { "/groups/#{wiki.container.full_path}/-/wikis/home" }

      :note_on_compliance_violation | ->(note) { "/#{note.project.full_path}/-/security/compliance_violations/#{note.noteable.id}#note_#{note.id}" }

      [:issue, :key_result, :group_level] | ->(issue) { "/groups/#{issue.namespace.full_path}/-/work_items/#{issue.iid}" }

      :ai_catalog_agent            | ->(item) { "/explore/ai-catalog/agents/#{item.id}" }
      :ai_catalog_flow             | ->(item) { "/explore/ai-catalog/flows/#{item.id}" }
      :ai_catalog_third_party_flow | ->(item) { "/explore/ai-catalog/agents/#{item.id}" }
      :ai_catalog_skill            | ->(item) { "/explore/ai-catalog/skills/#{item.id}" }
      :duo_workflows_workflow | ->(workflow) { "/#{workflow.project.full_path}/-/automate/agent-sessions/#{workflow.id}" }

      :work_item_decision | ->(decision) { "/#{decision.work_item.project.full_path}/-/work_items/#{decision.work_item.iid}?show=decision-log#decision_#{decision.id}" }
    end

    with_them do
      let(:object) { build_stubbed(*Array(factory)) }
      let(:path) { path_generator.call(object) }

      it 'returns the full URL' do
        expect(url_builder.build(object)).to eq("#{Settings.gitlab['url']}#{path}")
      end

      it 'returns only the path if only_path is set' do
        expect(url_builder.build(object, only_path: true)).to eq(path)
      end
    end

    context 'when passing a group wiki note' do
      let_it_be(:group) { create(:group) }
      let_it_be(:wiki_page_meta) { create(:wiki_page_meta, container: group) }
      let_it_be(:wiki_page_slug) { create(:wiki_page_slug, wiki_page_meta: wiki_page_meta, canonical: true) }

      let(:note) { build_stubbed(:note, noteable: wiki_page_meta, namespace: wiki_page_meta.namespace) }

      let(:path) { "/groups/#{group.full_path}/-/wikis/#{note.noteable.canonical_slug}#note_#{note.id}" }

      before do
        wiki_page_meta.canonical_slug = wiki_page_slug.slug
      end

      it 'returns the full URL' do
        expect(url_builder.build(note)).to eq("#{Gitlab.config.gitlab.url}#{path}")
      end

      it 'returns only the path if only_path is given' do
        expect(url_builder.build(note, only_path: true)).to eq(path)
      end
    end

    context 'when passing an AI catalog item without an id' do
      let(:item) do
        build(:ai_catalog_agent)
      end

      it 'returns nil' do
        expect(url_builder.build(item)).to be_nil
      end
    end

    context 'when passing an AI catalog Software Factory' do
      let(:item) { build_stubbed(:ai_catalog_software_factory) }

      it 'returns nil' do
        expect(url_builder.build(item)).to be_nil
      end
    end

    context 'when passing a group-level Duo Agent Platform session' do
      let(:root_group) { build_stubbed(:group) }
      let(:workflow) { build_stubbed(:duo_workflows_workflow, project: nil, namespace: namespace) }
      let(:path) { "/groups/#{root_group.full_path}/-/automate/agent-sessions/#{workflow.id}" }

      shared_examples 'a top-level group session URL' do
        it 'returns the full URL' do
          expect(url_builder.build(workflow)).to eq("#{Gitlab.config.gitlab.url}#{path}")
        end

        it 'returns only the path if only_path is set' do
          expect(url_builder.build(workflow, only_path: true)).to eq(path)
        end
      end

      context 'when the session belongs to a top-level group' do
        let(:namespace) { root_group }

        it_behaves_like 'a top-level group session URL'
      end

      context 'when the session belongs to a subgroup' do
        let(:namespace) { build_stubbed(:group, parent: root_group) }

        it_behaves_like 'a top-level group session URL'
      end

      context 'when the session group has no root ancestor' do
        let(:namespace) { root_group }

        before do
          allow(root_group).to receive(:root_ancestor).and_return(nil)
        end

        it 'returns nil' do
          expect(url_builder.build(workflow)).to be_nil
        end

        it 'returns nil if only_path is set' do
          expect(url_builder.build(workflow, only_path: true)).to be_nil
        end
      end
    end

    context 'when passing a personal namespace Duo Agent Platform session' do
      let(:workflow) { build_stubbed(:duo_workflows_workflow, project: nil, namespace: build_stubbed(:user_namespace)) }

      it 'returns nil' do
        expect(url_builder.build(workflow)).to be_nil
      end

      it 'returns nil if only_path is set' do
        expect(url_builder.build(workflow, only_path: true)).to be_nil
      end
    end

    context 'when passing an unsaved Duo Agent Platform session' do
      let(:workflow) { build(:duo_workflows_workflow, project: build_stubbed(:project)) }

      it 'returns nil' do
        expect(url_builder.build(workflow)).to be_nil
      end

      it 'returns nil if only_path is set' do
        expect(url_builder.build(workflow, only_path: true)).to be_nil
      end
    end
  end
end
