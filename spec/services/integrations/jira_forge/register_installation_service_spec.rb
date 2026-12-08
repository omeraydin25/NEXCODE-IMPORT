# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Integrations::JiraForge::RegisterInstallationService, feature_category: :integrations do
  let_it_be(:organization) { create(:common_organization) }
  let_it_be_with_reload(:installation) { create(:jira_connect_installation, organization: organization) }

  let(:tenant_info_url) { 'https://sample.atlassian.net/_edge/tenant_info' }
  let(:forge_installation_id) { "ari:cloud:ecosystem::installation/#{SecureRandom.uuid}" }
  let(:site_url) { nil }
  let(:forge_token) do
    instance_double(Atlassian::Forge::InvocationToken,
      installation_id: forge_installation_id, cloud_id: 'cloud-123',
      api_base_url: 'https://api.atlassian.com/ex/jira/cloud-123', site_url: site_url)
  end

  subject(:result) do
    described_class.execute(forge_token, organization_id: organization.id, client_key: installation.client_key)
  end

  shared_examples 'refuses a row whose site it cannot check' do
    it 'returns a conflict and does not change the row', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:conflict)
      expect(installation.reload.forge_installation_xid).to be_nil
    end
  end

  context 'when tenant_info cannot be reached' do
    before do
      stub_request(:get, tenant_info_url).to_raise(Errno::ECONNREFUSED)
    end

    it_behaves_like 'refuses a row whose site it cannot check'
  end

  context 'when tenant_info answers with a body that is not JSON' do
    before do
      stub_request(:get, tenant_info_url).to_return(status: 200, body: 'not json')
    end

    it_behaves_like 'refuses a row whose site it cannot check'
  end

  context 'when tenant_info answers with JSON that is not an object' do
    before do
      stub_request(:get, tenant_info_url).to_return(status: 200, body: '["cloudId"]')
    end

    it_behaves_like 'refuses a row whose site it cannot check'
  end

  context 'when the row has no base URL' do
    before do
      installation.update_column(:base_url, nil)
    end

    it_behaves_like 'refuses a row whose site it cannot check'

    it 'does not call tenant_info' do
      result

      expect(WebMock).not_to have_requested(:get, /tenant_info/)
    end
  end

  ['https://sample .atlassian.net', 'sample.atlassian.net'].each do |url|
    context "when the signed site URL #{url} has no valid host" do
      let(:site_url) { url }

      it_behaves_like 'refuses a row whose site it cannot check'
    end
  end

  context 'when the Forge installation id is not an ARI' do
    let(:forge_installation_id) { 'not-an-ari' }

    before do
      installation.update_column(:cloud_id, forge_token.cloud_id)
    end

    it 'returns 422 with the validation error', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:unprocessable_entity)
      expect(installation.reload.forge_installation_xid).to be_nil
    end
  end

  [Zlib::DataError, Net::HTTPHeaderSyntaxError].each do |error_class|
    context "when reading the tenant_info answer raises #{error_class}" do
      before do
        stub_request(:get, tenant_info_url).to_raise(error_class)
      end

      it_behaves_like 'refuses a row whose site it cannot check'
    end
  end

  context 'when the Cells claim fails on update' do
    before do
      installation.update_column(:cloud_id, forge_token.cloud_id)
      allow_next_found_instance_of(JiraConnectInstallation) do |record|
        allow(record).to receive(:update) do
          record.errors.add(:base, 'claim failed')
          raise Cells::TransactionRecord::Error, 'claim failed'
        end
      end
    end

    it 'returns 422 with the claim error', :aggregate_failures do
      expect(result).to be_error
      expect(result.reason).to eq(:unprocessable_entity)
      expect(result.message).to eq('claim failed')
    end
  end
end
