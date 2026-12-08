# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Members::BulkUpdateBase, feature_category: :groups_and_projects do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, owners: user) }
  let(:query) { GraphQL::Query.new(empty_schema, document: nil, context: {}, variables: {}) }
  let(:context) { GraphQL::Query::Context.new(query: query, values: { current_user: user }) }

  it 'raises a Gitlab::AbstractMethodError if the source_type method is called on the base class' do
    mutation = described_class.new(context: context, object: nil, field: nil)

    expect { mutation.resolve(group_id: group.to_gid.to_s) }.to raise_error(Gitlab::AbstractMethodError)
  end

  describe 'rate limiting' do
    let_it_be(:member) { create(:group_member, :developer, group: group) }

    let(:mutation) { Mutations::Members::Groups::BulkUpdate.new(context: context, object: nil, field: nil) }
    let(:args) do
      { group_id: group.to_global_id, user_ids: [member.user.to_global_id], access_level: Gitlab::Access::MAINTAINER }
    end

    it 'charges one unit per member, then updates them' do
      expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
        .with(:member_add_update, hash_including(cost: 1)).and_return(false)

      mutation.send(:ready?, **args) # loads the members to update, as GraphQL does before resolve
      result = mutation.resolve(**args)

      expect(result[:errors]).to be_empty
      expect(member.reload.access_level).to eq(Gitlab::Access::MAINTAINER)
    end

    it 'raises without updating the members when the request is over the limit' do
      allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_return(true)

      mutation.send(:ready?, **args)

      expect { mutation.resolve(**args) }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
      expect(member.reload.access_level).to eq(Gitlab::Access::DEVELOPER)
    end
  end
end
