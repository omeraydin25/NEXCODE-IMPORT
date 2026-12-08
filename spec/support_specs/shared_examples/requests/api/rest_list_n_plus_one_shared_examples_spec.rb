# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'a REST list endpoint without N+1 queries', :api, type: :request, feature_category: :api do
  include RestListNPlusOneHelpers

  let_it_be(:admin) { create(:admin) }
  # A fixed token: api(path, user) creates a token per call, which would grow this list.
  let_it_be(:admin_token) { create(:personal_access_token, :admin_mode, user: admin) }

  let(:api_request) { -> { get api('/personal_access_tokens', personal_access_token: admin_token) } }
  let(:add_record) { -> { create_token_with_ip('192.0.2.2') } }

  def create_token_with_ip(ip_address)
    token = create(:personal_access_token)
    token.last_used_ips.create!(organization: token.organization, ip_address: ip_address)
  end

  def expect_check_to_fail_with(message)
    expect { expect_no_n_plus_one_when_list_grows }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, message)
  end

  it_behaves_like 'a REST list endpoint without N+1 queries'

  it 'fails when the endpoint runs a query per record' do
    allow(PersonalAccessToken).to receive(:preload_last_used_ips) { PersonalAccessToken.all }

    expect_check_to_fail_with(/Expected a maximum of \d+ queries, got \d+/)
  end

  it 'fails when the endpoint makes a Gitaly call per record' do
    repository = create(:project, :small_repo).repository.raw_repository
    allow_next_found_instance_of(PersonalAccessToken) do |token|
      allow(token).to receive(:recent_used_ips).and_wrap_original do |original|
        repository.exists?
        original.call
      end
    end

    expect_check_to_fail_with(/Expected a maximum of \d+ Gitaly calls, got \d+/)
  end

  context 'when add_record adds nothing to the list' do
    let(:add_record) { -> {} }

    it 'fails' do
      expect_check_to_fail_with(/expected: > \d+/)
    end
  end
end
