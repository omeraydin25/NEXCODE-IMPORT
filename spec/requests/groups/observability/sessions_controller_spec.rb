# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::Observability::SessionsController, feature_category: :observability do
  let(:group) { create(:group, :public) }
  let(:user) { create(:user, maintainer_of: group) }

  let!(:observability_setting) do
    create(:observability_group_o11y_setting, group: group, o11y_service_url: 'https://o11y.example.com')
  end

  before do
    sign_in(user)
    stub_feature_flags(observability_sass_features: group, observability_per_user_bff_auth: group)
  end

  describe 'POST #create' do
    subject(:make_request) { post group_observability_session_path(group) }

    it_behaves_like 'observability BFF session actions'

    context 'when no group in the hierarchy has an Observability setting' do
      let!(:observability_setting) { nil }

      it 'returns 404 without minting a session' do
        expect(::Observability::O11yBffSession).not_to receive(:generate_tokens)

        make_request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end

  context 'when the group is covered by a parent group setting' do
    let_it_be(:parent) { create(:group) }
    let_it_be(:subgroup) { create(:group, parent: parent) }
    let_it_be(:parent_developer) { create(:user) }
    let_it_be(:subgroup_owner) { create(:user) }
    let_it_be(:subgroup_owner_parent_developer) { create(:user) }
    let_it_be(:parent_setting) do
      create(:observability_group_o11y_setting, group: parent, o11y_service_url: 'https://parent-o11y.example.com')
    end

    subject(:make_request) { post group_observability_session_path(subgroup) }

    before_all do
      parent.add_developer(parent_developer)
      subgroup.add_owner(subgroup_owner)
      parent.add_developer(subgroup_owner_parent_developer)
      subgroup.add_owner(subgroup_owner_parent_developer)
    end

    before do
      stub_feature_flags(observability_sass_features: parent, observability_per_user_bff_auth: parent)
    end

    shared_examples 'mints a session with the parent group role' do |expected_role|
      it 'resolves the SigNoz role against the parent group' do
        expect(::Observability::O11yBffSession).to receive(:generate_tokens) do |args|
          expect(args).to include(o11y_settings: parent_setting, user: acting_user, access_resource: parent)
          expect(::Observability::O11yBffSession.new(**args).send(:signoz_role)).to eq(expected_role)

          { accessJwt: 'a-jwt', refreshJwt: 'r-jwt' }
        end

        make_request

        expect(response).to have_gitlab_http_status(:ok)
      end
    end

    context 'when the user is a developer of the parent group' do
      let(:acting_user) { parent_developer }

      before do
        sign_in(acting_user)
      end

      it_behaves_like 'mints a session with the parent group role', 'EDITOR'
    end

    context 'when the user owns the subgroup and is a developer of the parent group' do
      let(:acting_user) { subgroup_owner_parent_developer }

      before do
        sign_in(acting_user)
      end

      it_behaves_like 'mints a session with the parent group role', 'EDITOR'
    end

    context 'when the user is only an owner of the subgroup' do
      before do
        # Enabled for the subgroup too, so only the permission check can refuse them.
        stub_feature_flags(
          observability_sass_features: [parent, subgroup],
          observability_per_user_bff_auth: [parent, subgroup]
        )
        sign_in(subgroup_owner)
      end

      it 'returns 404 without minting a session' do
        expect(::Observability::O11yBffSession).not_to receive(:generate_tokens)

        make_request

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end
  end
end
