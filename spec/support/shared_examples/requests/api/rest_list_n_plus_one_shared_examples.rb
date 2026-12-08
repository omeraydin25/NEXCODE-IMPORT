# frozen_string_literal: true

# Requires `api_request`, a lambda that sends the list request, and `add_record`,
# a lambda that creates one more record the list returns. Give each new record its
# own associations (author, project, ...) so a missing preload adds queries.
module RestListNPlusOneHelpers
  def expect_no_n_plus_one_when_list_grows(threshold: 0, skip_cached: true)
    add_record.call # with an empty list, preloads would run no queries in the control
    api_request.call # warm up

    control_gitaly_calls = 0
    control = ActiveRecord::QueryRecorder.new(skip_cached: skip_cached) do
      control_gitaly_calls = count_gitaly_calls { api_request.call }
    end
    expect(response).to have_gitlab_http_status(:ok)
    control_size = json_response.size

    add_record.call

    gitaly_calls = 0
    matcher = skip_cached ? exceed_query_limit(control) : exceed_all_query_limit(control)
    expect { gitaly_calls = count_gitaly_calls { api_request.call } }.not_to matcher.with_threshold(threshold)
    expect(json_response.size).to be > control_size
    expect(gitaly_calls).to be <= control_gitaly_calls,
      "Expected a maximum of #{control_gitaly_calls} Gitaly calls, got #{gitaly_calls}"
  end

  private

  # @note Gitaly's own counter lives in the request store, which is cleared when each request ends.
  def count_gitaly_calls
    calls = 0
    allow(Gitlab::GitalyClient).to receive(:call).and_wrap_original do |original, *args, **kwargs, &block|
      calls += 1
      original.call(*args, **kwargs, &block)
    end

    yield
    calls
  end
end

RSpec.shared_examples 'a REST list endpoint without N+1 queries' do |threshold: 0, skip_cached: true|
  include RestListNPlusOneHelpers

  it 'does not run more queries or Gitaly calls when the list grows' do
    expect_no_n_plus_one_when_list_grows(threshold: threshold, skip_cached: skip_cached)
  end
end
