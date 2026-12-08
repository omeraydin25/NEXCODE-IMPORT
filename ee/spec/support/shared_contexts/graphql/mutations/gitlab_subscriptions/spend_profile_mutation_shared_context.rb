# frozen_string_literal: true

# Requires `mutation_name`, `cdot_mutation_name` (the CustomersDot field), `mutation_args` (without the scope),
# and the `client_method` and `client_args` they map to.
RSpec.shared_context 'with a spend profile mutation' do
  include GraphqlHelpers

  let_it_be(:admin) { create(:admin) }
  let_it_be(:owner) { create(:user) }
  let_it_be(:maintainer) { create(:user) }
  let_it_be(:developer) { create(:user) }
  let_it_be(:guest) { create(:user) }
  let_it_be(:non_member) { create(:user) }
  let_it_be(:root_group) do
    create(:group, owners: owner, maintainers: maintainer, developers: developer, guests: guest)
  end

  let(:spend_profile) do
    {
      id: '7', name: 'Team A', sharedCap: 500.0, sharedCapEnabled: true, isDefault: false,
      membersCount: 0, sharedCreditsUsed: 0.0
    }
  end

  let(:cdot_success_response) { { success: true, spendProfile: spend_profile } }
  let(:scope_args) { { namespace_path: root_group.full_path } }
  let(:mutation_input) { scope_args.merge(mutation_args) }

  let(:mutation) do
    graphql_mutation(mutation_name, mutation_input, <<~FIELDS)
      spendProfile {
        id
        name
        sharedCap
        sharedCapEnabled
        isDefault
        membersCount
        sharedCreditsUsed
      }
      errors
    FIELDS
  end

  let(:mutation_response) { graphql_mutation_response(mutation_name) }

  def stub_client(license_key: nil, namespace_id: root_group.id, response: cdot_success_response)
    client = instance_double(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
    allow(client).to receive(client_method).with(**client_args).and_return(response)
    allow(Gitlab::SubscriptionPortal::SubscriptionUsageClient)
      .to receive(:new).with(license_key: license_key, namespace_id: namespace_id).and_return(client)
    client
  end

  def stub_cdot_http_response(parsed_response)
    stub_const('Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_EMAIL', 'gl_com_api@gitlab.com')
    stub_const('Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_TOKEN', 'customer_admin_token')
    allow(Gitlab::HTTP).to receive(:post).and_return(
      instance_double(
        HTTParty::Response, response: Net::HTTPSuccess.new(1.0, '200', 'OK'), parsed_response: parsed_response
      )
    )
  end

  def top_level_error_response(message)
    { data: { cdot_mutation_name => nil }, errors: [{ message: message }] }
  end
end
