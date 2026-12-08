# frozen_string_literal: true

# A request authenticated by a Forge Invocation Token. Signature verification
# is stubbed; the bearer only needs the RS256 + kid header of a FIT.
RSpec.shared_context 'with a Forge Invocation Token' do
  let(:forge_installation_xid) { "ari:cloud:ecosystem::installation/#{SecureRandom.uuid}" }
  let(:forge_cloud_id) { 'cloud-123' }
  let(:forge_api_base_url) { "https://api.atlassian.com/ex/jira/#{forge_cloud_id}" }
  let(:forge_site_url) { nil }

  let(:forge_headers) do
    header = Base64.urlsafe_encode64({ alg: 'RS256', kid: 'abc' }.to_json, padding: false)
    payload = Base64.urlsafe_encode64({}.to_json, padding: false)

    { 'Authorization' => "Bearer #{header}.#{payload}.signature" }
  end

  before do
    stub_application_setting(jira_forge_app_id: 'ari:cloud:ecosystem::app/00000000-0000-0000-0000-000000000000')

    allow(Atlassian::Forge::InvocationToken).to receive(:new).and_return(
      instance_double(Atlassian::Forge::InvocationToken,
        valid?: true, installation_id: forge_installation_xid, cloud_id: forge_cloud_id,
        api_base_url: forge_api_base_url, site_url: forge_site_url)
    )
  end
end
