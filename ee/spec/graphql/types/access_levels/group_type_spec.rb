# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['AccessLevelGroup'], feature_category: :source_code_management do
  include GraphqlHelpers

  subject { described_class }

  let(:expected_fields) { %w[id name web_url web_path avatar_url parent] }

  it { is_expected.to require_graphql_authorizations(:read_group) }
  it { is_expected.to have_graphql_fields(expected_fields).only }

  describe '#web_path' do
    let_it_be(:group) { create(:group) }
    let_it_be(:user) { create(:user, guest_of: group) }

    it 'returns the relative path of the group' do
      expect(resolve_field(:web_path, group, current_user: user)).to eq("/groups/#{group.full_path}")
    end
  end
end
