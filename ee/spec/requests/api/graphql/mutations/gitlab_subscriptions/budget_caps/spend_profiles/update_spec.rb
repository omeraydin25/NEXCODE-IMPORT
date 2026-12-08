# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SpendProfileUpdate mutation', :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  using RSpec::Parameterized::TableSyntax

  include_context 'with a spend profile mutation'

  let(:mutation_name) { :spend_profile_update }
  let(:cdot_mutation_name) { :spendProfileUpdate }
  let(:mutation_args) { { id: '7', name: 'Team B', shared_cap: 600.0, shared_cap_enabled: false } }
  let(:client_method) { :update_spend_profile }
  let(:client_args) { { id: '7', name: 'Team B', shared_cap: 600.0, shared_cap_enabled: false } }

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

  context 'with argument handling', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }

    where(:mutation_args, :client_args) do
      { id: '7', name: 'Team B' }                | { id: '7', name: 'Team B' }
      { id: '7', shared_cap_enabled: true }      | { id: '7', shared_cap_enabled: true }
      { id: '7', shared_cap: nil }               | { id: '7', shared_cap: nil }
      { id: '7', shared_cap: 0.0 }               | { id: '7', shared_cap: 0.0 }
    end

    with_them do
      it 'passes only the given arguments to CustomersDot' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:update_spend_profile).with(**client_args)
      end
    end

    context 'with invalid arguments' do
      where(:mutation_args, :error) do
        { id: '7' }                          | /At least one of \[name, sharedCap, sharedCapEnabled\] arguments/
        { id: '7', name: nil }               | /name can't be null/
        { id: '7', shared_cap_enabled: nil } | /sharedCapEnabled can't be null/
        { id: '7', shared_cap: -1.0 }        | /sharedCap must be greater than or equal to 0/
        { name: 'Team B' }                   | /SpendProfileUpdateInput! was provided invalid value for id/
      end

      with_them do
        it 'returns a validation error without calling CustomersDot' do
          expect(Gitlab::SubscriptionPortal::SubscriptionUsageClient).not_to receive(:new)

          post_graphql_mutation(mutation, current_user: current_user)

          expect_graphql_errors_to_include(error)
        end
      end
    end
  end
end
