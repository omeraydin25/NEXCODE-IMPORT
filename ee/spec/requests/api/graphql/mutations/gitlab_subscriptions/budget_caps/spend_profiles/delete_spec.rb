# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SpendProfileDelete mutation', :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  include_context 'with a spend profile mutation'

  let(:mutation_name) { :spend_profile_delete }
  let(:cdot_mutation_name) { :spendProfileDelete }
  let(:mutation_args) { { id: '7' } }
  let(:client_method) { :delete_spend_profile }
  let(:client_args) { { id: '7' } }

  it_behaves_like 'a spend profile mutation'

  context 'when CustomersDot does not find the spend profile in the scope', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }

    it 'returns the error', :aggregate_failures do
      stub_cdot_http_response(
        { data: { cdot_mutation_name => { spendProfile: nil, errors: ['Spend profile not found'] } } }
      )

      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['spendProfile']).to be_nil
      expect(mutation_response['errors']).to eq(['Spend profile not found'])
    end
  end

  context 'when CustomersDot rejects deleting the default spend profile', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }
    let(:message) { "The default spend profile can't be deleted. Set sharedCapEnabled to false instead" }

    it 'returns the error', :aggregate_failures do
      stub_cdot_http_response({ data: { cdot_mutation_name => { spendProfile: nil, errors: [message] } } })

      post_graphql_mutation(mutation, current_user: current_user)

      expect(mutation_response['spendProfile']).to be_nil
      expect(mutation_response['errors']).to eq([message])
    end
  end

  context 'without an ID', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }
    let(:mutation_args) { {} }

    it 'returns a validation error without calling CustomersDot' do
      expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

      post_graphql_mutation(mutation, current_user: current_user)

      expect_graphql_errors_to_include(/SpendProfileDeleteInput! was provided invalid value for id/)
    end
  end
end
