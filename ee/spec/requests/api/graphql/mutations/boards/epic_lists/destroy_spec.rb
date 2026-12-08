# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Destroy an epic board list', feature_category: :planning_views do
  include GraphqlHelpers

  let_it_be_with_refind(:current_user) { create(:user) }
  let_it_be(:group) { create(:group, :private) }
  let_it_be(:board) { create(:epic_board, group: group) }
  let_it_be_with_refind(:list) { create(:epic_list, epic_board: board) }

  let(:variables) do
    {
      list_id: global_id_of(list)
    }
  end

  let(:mutation) do
    graphql_mutation(:epic_board_list_destroy, variables)
  end

  let(:mutation_response) { graphql_mutation_response(:epic_board_list_destroy) }

  before do
    stub_licensed_features(epics: true)
  end

  it_behaves_like 'board lists destroy request' do
    let(:klass) { Boards::EpicList }
  end

  it_behaves_like 'authorizing granular token permissions for GraphQL',
    [:delete_epic_board_list, :read_epic_board_list] do
    let(:user) { current_user }
    let(:boundary_object) { group }
    let(:request) { post_graphql_mutation(mutation, token: { personal_access_token: pat }) }

    before_all do
      group.add_maintainer(current_user)
    end
  end
end
