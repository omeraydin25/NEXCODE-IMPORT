# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mcp::Tools::Wikis::GetWikiPageTool, feature_category: :mcp_server do
  let_it_be(:user) { create(:user) }
  let_it_be(:group, freeze: false) { create(:group) }

  let(:params) { { slug: 'home', group_id: group.full_path } }
  let(:tool) { described_class.new(current_user: user, params: params, access_token: nil) }

  before_all do
    group.add_developer(user)
  end

  describe '#build_variables' do
    context 'when group_id is a numeric ID' do
      let(:params) { { slug: 'home', group_id: group.id.to_s } }

      it 'resolves the numeric ID to the group global ID' do
        expect(tool.build_variables[:namespaceId]).to eq(group.to_global_id.to_s)
      end
    end
  end

  describe '#execute' do
    shared_examples 'a group wiki the user cannot access' do
      let(:result) { tool.execute }

      it 'returns a not-found message without exposing wiki data', :aggregate_failures do
        expect(result[:isError]).to be(true)
        expect(result[:content].first[:text]).to include(
          "Wiki page '#{params[:slug]}' not found"
        )
        expect(::Mcp::Tools::Base::Response.error_reason(result)).to eq(:not_found)
      end
    end

    context 'when group wikis are licensed' do
      # Gitaly wiki writes aren't rolled back between examples, so each example needs its own group.
      let(:licensed_group) { create(:group).tap { |licensed| licensed.add_developer(user) } }
      let(:wiki_page) { create(:wiki_page, container: licensed_group) }
      let(:params) { { slug: wiki_page.slug, group_id: licensed_group.full_path } }

      before do
        stub_licensed_features(group_wikis: true)
      end

      it 'returns the group wiki page content', :aggregate_failures do
        result = tool.execute

        expect(result[:isError]).to be(false)
        expect(result[:structuredContent]).to include(
          'title' => wiki_page.title,
          'content' => wiki_page.content
        )
      end

      context 'when the wiki page does not exist' do
        let(:params) { { slug: 'home', group_id: licensed_group.full_path } }

        it_behaves_like 'a group wiki the user cannot access'
      end

      context 'when the user cannot read the wiki even though the group is licensed for it' do
        let(:licensed_group) { create(:group, :public, :wiki_private) }

        it_behaves_like 'a group wiki the user cannot access'
      end
    end

    context "when the group's plan does not include group wikis (e.g. trial or credit access)" do
      let(:unlicensed_group) { create(:group).tap { |unlicensed| unlicensed.add_developer(user) } }
      let(:params) { { slug: wiki_page.slug, group_id: unlicensed_group.full_path } }
      let(:wiki_page) do
        stub_licensed_features(group_wikis: true)
        create(:wiki_page, container: unlicensed_group)
      end

      before do
        wiki_page
        stub_licensed_features(group_wikis: false)
      end

      it_behaves_like 'a group wiki the user cannot access'
    end
  end
end
