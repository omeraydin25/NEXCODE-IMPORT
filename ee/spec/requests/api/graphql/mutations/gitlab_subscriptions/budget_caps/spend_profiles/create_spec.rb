# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'SpendProfileCreate mutation', :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  using RSpec::Parameterized::TableSyntax

  include_context 'with a spend profile mutation'

  let(:mutation_name) { :spend_profile_create }
  let(:cdot_mutation_name) { :spendProfileCreate }
  let(:mutation_args) { { name: 'Team A', shared_cap: 500.0, shared_cap_enabled: true } }
  let(:client_method) { :create_spend_profile }
  let(:client_args) { { name: 'Team A', shared_cap: 500.0, shared_cap_enabled: true, is_default: false } }

  it_behaves_like 'a spend profile mutation'

  context 'with argument handling', :saas_gitlab_com_subscriptions do
    let(:current_user) { owner }

    context 'when creating the default spend profile without a shared cap' do
      let(:mutation_args) { { name: 'Everyone', shared_cap_enabled: false, is_default: true } }
      let(:client_args) { { name: 'Everyone', shared_cap: nil, shared_cap_enabled: false, is_default: true } }

      it 'passes isDefault and a nil shared cap to CustomersDot' do
        client = stub_client

        post_graphql_mutation(mutation, current_user: current_user)

        expect(client).to have_received(:create_spend_profile).with(**client_args)
      end
    end

    context 'with an explicit null or zero shared cap' do
      where(shared_cap: [nil, 0.0])

      with_them do
        let(:mutation_args) { { name: 'Team A', shared_cap: shared_cap, shared_cap_enabled: false } }
        let(:client_args) { { name: 'Team A', shared_cap: shared_cap, shared_cap_enabled: false, is_default: false } }

        it 'passes the shared cap to CustomersDot' do
          client = stub_client

          post_graphql_mutation(mutation, current_user: current_user)

          expect(client).to have_received(:create_spend_profile).with(**client_args)
        end
      end
    end

    context 'when the payload requests the members' do
      let_it_be(:member) { create(:user) }

      let(:mutation) do
        graphql_mutation(mutation_name, mutation_input, <<~FIELDS)
          spendProfile {
            id
            members { nodes { userId } }
          }
          errors
        FIELDS
      end

      it 'fetches them with the same client' do
        client = stub_client
        allow(client).to receive(:get_spend_profile).with(id: '7', members_request: { entity_ids: nil, args: {} })
          .and_return({ success: true, spendProfile: { id: '7', members: { nodes: [{ entityId: member.id.to_s }] } } })

        post_graphql_mutation(mutation, current_user: current_user)

        expect(mutation_response.dig('spendProfile', 'members', 'nodes'))
          .to eq([{ 'userId' => member.to_global_id.to_s }])
      end
    end

    where(:mutation_args, :error) do
      { name: 'Team A', shared_cap: -1.0, shared_cap_enabled: true } | /sharedCap must be greater than or equal to 0/
      { name: 'Team A', shared_cap_enabled: true, is_default: nil } | /isDefault can't be null/
      { shared_cap_enabled: true } | /SpendProfileCreateInput! was provided invalid value for name/
      { name: 'Team A' } | /SpendProfileCreateInput! was provided invalid value for sharedCapEnabled/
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
