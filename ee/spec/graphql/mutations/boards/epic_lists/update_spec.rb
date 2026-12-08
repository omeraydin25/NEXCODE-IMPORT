# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Boards::EpicLists::Update, feature_category: :planning_views do
  let_it_be(:group)    { create(:group, :private) }
  let_it_be(:board)    { create(:epic_board, group: group) }
  let_it_be(:reporter) { create(:user) }
  let_it_be(:guest)    { create(:user) }
  let_it_be(:list)     { create(:epic_list, epic_board: board, position: 0) }
  let_it_be(:list2)    { create(:epic_list, epic_board: board) }

  before do
    stub_licensed_features(epics: true)
  end

  context 'on epic boards' do
    it_behaves_like 'update board list mutation' do
      let(:list_argument) { { list_id: list.to_global_id } }
    end

    context 'when the list does not exist' do
      include GraphqlHelpers

      let(:current_user) { reporter }
      let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }
      let(:list_id) { GlobalID.new(::Gitlab::GlobalId.build(model_name: ::Boards::EpicList.name, id: non_existing_record_id)) }

      it 'raises an error' do
        expect { mutation.resolve(list_id: list_id, position: 1) }
          .to raise_error(GraphQL::ExecutionError, /No object found for `listId:/)
      end
    end
  end
end
