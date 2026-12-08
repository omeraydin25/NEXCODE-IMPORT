# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::Vulnerabilities::BulkDismiss, feature_category: :vulnerability_management do
  include GraphqlHelpers

  let_it_be(:project) { create(:project) }
  let_it_be(:current_user) { create(:user, maintainer_of: project) }
  let_it_be(:vulnerabilities) { create_list(:vulnerability, 2, :with_findings, project: project) }

  let(:mutation) { described_class.new(object: nil, context: query_context, field: nil) }
  let(:vulnerability_ids) { vulnerabilities.map(&:to_global_id) }
  let(:comment) { 'Dismissal Feedback' }
  let(:dismissal_reason) { 'used_in_tests' }

  before do
    stub_licensed_features(security_dashboard: true)
  end

  subject(:mutation_result) do
    mutation.resolve(
      vulnerability_ids: vulnerability_ids,
      comment: comment,
      dismissal_reason: dismissal_reason
    )
  end

  describe '#resolve' do
    it 'does not introduce N+1 errors' do
      control = ActiveRecord::QueryRecorder.new { mutation_result }

      # Add more vulnerabilities to the project to ensure the query count is stable
      create(:vulnerability, :with_findings, project: project)

      expect do
        mutation.resolve(
          vulnerability_ids: vulnerability_ids,
          comment: comment,
          dismissal_reason: dismissal_reason
        )
      end.not_to exceed_query_limit(control)
    end
  end

  it_behaves_like 'a vulnerability bulk update rate limited mutation' do
    let(:service_class) { ::Vulnerabilities::BulkDismissService }
    let(:enforce_flag) { :enforce_vulnerability_bulk_dismiss_rate_limit }
    let(:resolve_args) do
      { vulnerability_ids: vulnerability_ids, comment: comment, dismissal_reason: dismissal_reason }
    end

    before do
      stub_application_setting(
        vulnerability_bulk_dismiss_per_minute_limit: 2,
        vulnerability_bulk_dismiss_per_hour_limit: 2
      )
    end
  end

  describe 'rate limits set to 0', :clean_gitlab_redis_rate_limiting do
    using RSpec::Parameterized::TableSyntax

    let(:request) { ActionDispatch::TestRequest.create }
    let(:rate_limited_mutation) do
      described_class.new(object: nil, context: query_context(request: request), field: nil)
    end

    subject(:resolve) do
      rate_limited_mutation.resolve(
        vulnerability_ids: vulnerability_ids, comment: comment, dismissal_reason: dismissal_reason
      )
    end

    before do
      stub_application_setting(
        vulnerability_bulk_dismiss_per_minute_limit: minute_limit,
        vulnerability_bulk_dismiss_per_hour_limit: hourly_limit
      )

      allow_next_instance_of(::Vulnerabilities::BulkDismissService) do |service|
        allow(service).to receive(:execute).and_return(ServiceResponse.success(payload: { vulnerabilities: [] }))
      end

      # More calls than any limit this mutation has had. A limit of 0 does not count them.
      described_class::RATE_LIMIT_KEYS.each do |key|
        Gitlab::ApplicationRateLimiter.throttled?(key, scope: { user: current_user }, cost: 20_000)
      end
    end

    context 'when both limits are 0' do
      let(:minute_limit) { 0 }
      let(:hourly_limit) { 0 }

      it 'does not reject or log the call' do
        expect(Gitlab::AuthLogger).not_to receive(:error)

        expect { resolve }.not_to raise_error
      end
    end

    context 'when only one limit is 0' do
      where(:minute_limit, :hourly_limit) do
        0 | 2
        2 | 0
      end

      with_them do
        it 'still applies the other limit' do
          expect { resolve }.to raise_error(Gitlab::Graphql::Errors::ResourceNotAvailable)
        end
      end
    end
  end
end
