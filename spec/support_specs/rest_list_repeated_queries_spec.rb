# frozen_string_literal: true

require 'spec_helper'

RSpec.describe RestListRepeatedQueries, :api, type: :request, feature_category: :api do
  let_it_be(:admin) { create(:admin) }
  let_it_be(:admin_token) { create(:personal_access_token, :admin_mode, user: admin) }
  let(:report_dir) { Dir.mktmpdir }

  before_all do
    2.times do |i|
      token = create(:personal_access_token)
      token.last_used_ips.create!(organization: token.organization, ip_address: "192.0.2.#{i + 1}")
    end
  end

  subject(:list_tokens) { get api('/personal_access_tokens', personal_access_token: admin_token) }

  # Keeps this spec's planted N+1 out of the report CI collects.
  before do
    stub_const("#{described_class}::REPORT_DIR", report_dir)
  end

  after do
    FileUtils.rm_rf(report_dir)
  end

  it 'reports nothing for a list that preloads its associations' do
    expect { list_tokens }.not_to change { described_class.findings.size }
  end

  context 'when the list runs a query once per row' do
    let(:endpoint) { 'GET /api/:version/personal_access_tokens' }

    before do
      allow(PersonalAccessToken).to receive(:preload_last_used_ips) { PersonalAccessToken.all }
    end

    it 'fails and reports the query in fail mode' do
      stub_env('REST_LIST_REPEATED_QUERIES', 'fail')

      expect { list_tokens }.to raise_error(
        RSpec::Expectations::ExpectationNotMetError,
        /#{Regexp.escape(endpoint)} runs a query once per row:\n- personal_access_token_last_used_ips/
      )
      expect(described_class.findings.last).to have_attributes(
        location: a_string_including('spec/support_specs/rest_list_repeated_queries_spec.rb'),
        endpoint: endpoint,
        path: '/api/v4/personal_access_tokens',
        table: 'personal_access_token_last_used_ips',
        rows: 3
      )
      expect(Dir[File.join(report_dir, '*.ndjson')]).to be_present
    end

    it 'passes in fail mode when the endpoint and table are on the allow list' do
      stub_env('REST_LIST_REPEATED_QUERIES', 'fail')
      allow(described_class).to receive(:allowlist).and_return(endpoint => ['personal_access_token_last_used_ips'])

      expect { list_tokens }.to change { described_class.findings.size }.by(1)
    end

    it 'only reports by default' do
      stub_env('REST_LIST_REPEATED_QUERIES', nil)

      expect { list_tokens }.to change { described_class.findings.size }.by(1)
    end
  end

  it 'ignores a response that is not a list' do
    expect { get api('/personal_access_tokens/self', personal_access_token: admin_token) }
      .not_to change { described_class.findings.size }
  end

  it 'keys a query without FROM by the table it writes, or else by its fingerprint' do
    expect(described_class.send(:table_of, 'UPDATE "users" SET "name" = 1', 'fp')).to eq('users')
    expect(described_class.send(:table_of, 'SELECT 1', 'fp')).to eq('fp')
  end
end
