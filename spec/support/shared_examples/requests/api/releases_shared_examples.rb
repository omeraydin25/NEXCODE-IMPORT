# frozen_string_literal: true

RSpec.shared_examples 'a release write refused over the release write limits' do
  before do
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?).and_call_original
    allow(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
      .with(:release_writes_per_user, scope: { user: maintainer }).and_return(true)
  end

  it 'returns 429 with a Retry-After header', :aggregate_failures do
    write_release

    expect(response).to have_gitlab_http_status(:too_many_requests)
    expect(response.headers['Retry-After']).to eq(60)
    expect(json_response['message']).to eq(Gitlab::ApplicationRateLimiter.throttled_error_message)
  end
end
