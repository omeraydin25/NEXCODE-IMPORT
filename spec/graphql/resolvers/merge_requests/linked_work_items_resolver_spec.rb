# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Resolvers::MergeRequests::LinkedWorkItemsResolver, :clean_gitlab_redis_rate_limiting,
  feature_category: :code_review_workflow do
  include GraphqlHelpers

  describe '#resolve' do
    let_it_be(:user) { create(:user) }
    let_it_be(:project) { create(:project, :public, :repository, :with_jira_integration) }
    let_it_be(:merge_request) { create(:merge_request, :simple, source_project: project) }

    let(:current_user) { nil }
    let(:request) { ActionDispatch::TestRequest.create }
    let(:throttled_message) { 'This endpoint has been requested too many times. Try again later.' }

    subject(:resolve_linked_work_items) do
      resolve(described_class, obj: merge_request, ctx: { current_user: current_user, request: request })
    end

    context 'when anonymous and the request has no IP address' do
      before do
        allow(request).to receive(:ip).and_return(nil)
      end

      it 'counts against the IP address the ActionCable worker set' do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled_request?)
          .with(request, nil, :merge_request_closes_issues, scope: { ip: '198.51.100.1' })
          .and_return(false)

        Gitlab::IpAddressState.with('198.51.100.1') do
          expect(resolve_linked_work_items).to eq([])
        end
      end

      context 'when no IP address is available' do
        before do
          stub_feature_flags(merge_request_closes_issues_rate_limit: false)
        end

        it 'blocks the request without consulting the limiter, even while the flag is disabled' do
          expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled_request?)
          expect(Gitlab::ApplicationRateLimiter).not_to receive(:throttled?)

          expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ResourceNotAvailable, throttled_message) do
            resolve_linked_work_items
          end
        end
      end
    end

    context 'when anonymous and the context has no request' do
      let(:request) { nil }

      it 'counts against the IP address the ActionCable worker set' do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:merge_request_closes_issues, scope: { ip: '198.51.100.1' })
          .and_return(false)

        Gitlab::IpAddressState.with('198.51.100.1') do
          expect(resolve_linked_work_items).to eq([])
        end
      end
    end

    context 'when signed in and the context has no request' do
      let(:request) { nil }
      let(:current_user) { user }

      it 'counts against the limit without the request' do
        expect(Gitlab::ApplicationRateLimiter).to receive(:throttled?)
          .with(:merge_request_closes_issues, scope: { user: user })
          .and_return(true)

        expect_graphql_error_to_be_created(Gitlab::Graphql::Errors::ResourceNotAvailable, throttled_message) do
          resolve_linked_work_items
        end
      end
    end
  end
end
