# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::UsageLimitResolver, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let(:root_namespace_id) { 4242 }
  let(:resolve_url) { "#{::Gitlab::Routing.url_helpers.subscription_portal_url}/api/v1/consumers/resolve" }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }
  let(:logger) { instance_double(ArtifactRegistry::Logger, info: nil, warn: nil, error: nil) }

  subject(:verdict) { described_class.new.resolve(root_namespace_id: root_namespace_id) }

  before do
    allow(ArtifactRegistry::Logger).to receive(:build).and_return(logger)
  end

  def stub_resolve(status:, body: nil, headers: json_headers)
    stub_request(:get, resolve_url)
      .with(query: hash_including({}))
      .to_return(status: status, body: body.nil? ? '' : body.to_json, headers: headers)
  end

  describe '#resolve' do
    describe 'the request', :saas_gitlab_com_subscriptions do
      it 'is one GET carrying the saas realm, the payer, and the registry event and feature names',
        :aggregate_failures do
        request = stub_request(:get, resolve_url)
          .with(query: {
            'realm' => 'saas',
            'root_namespace_id' => root_namespace_id.to_s,
            'event_type' => 'artifact_registry_component',
            'feature_qualified_name' => 'artifact_registry_component/v1',
            'instance_version' => Gitlab::VERSION
          })
          .to_return(status: 200, body: '{}', headers: json_headers)

        verdict

        expect(request).to have_been_requested.once
        expect(a_request(:head, resolve_url).with(query: hash_including({}))).not_to have_been_made
      end

      it 'presents the CustomersDot admin credential and no user token', :aggregate_failures do
        stub_resolve(status: 200, body: {})

        verdict

        expect(
          a_request(:get, resolve_url).with(
            query: hash_including({}),
            headers: {
              'X-Admin-Email' => Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_EMAIL,
              'X-Admin-Token' => Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_TOKEN
            }
          )
        ).to have_been_made.once
        expect(
          a_request(:get, resolve_url).with(query: hash_including({})) do |req|
            req.headers.key?('Authorization') || req.uri.query_values.key?('user_id')
          end
        ).not_to have_been_made
      end

      it 'uses a 2-second open timeout and a 5-second read timeout' do
        stub_resolve(status: 200, body: {})
        expect(Gitlab::HTTP).to receive(:get)
          .with(resolve_url, hash_including(open_timeout: 2, read_timeout: 5, max_retries: 0))
          .and_call_original

        verdict
      end

      it 'does not retry a request that timed out', :aggregate_failures do
        stub_request(:get, resolve_url).with(query: hash_including({})).to_timeout

        expect(verdict.unknown?).to be(true)
        expect(a_request(:get, resolve_url).with(query: hash_including({}))).to have_been_made.once
      end

      it 'ignores Cache-Control and asks again on every call' do
        stub_resolve(status: 200, body: {}, headers: json_headers.merge('Cache-Control' => 'max-age=600'))
        resolver = described_class.new

        2.times { resolver.resolve(root_namespace_id: root_namespace_id) }

        expect(a_request(:get, resolve_url).with(query: hash_including({}))).to have_been_made.twice
      end
    end

    describe 'the verdict table', :saas_gitlab_com_subscriptions do
      where(:status, :block_reason, :expected) do
        200 | nil                          | :allowed
        402 | 'usage_not_allowed'          | :blocked
        402 | 'overage_terms_not_accepted' | :blocked
        402 | 'no_billable_source_error'   | :unknown
        402 | 'community_plan_error'       | :unknown
        402 | 'amazon_q_plan_error'        | :unknown
        402 | 'resolution_error'           | :unknown
        402 | 'a_reason_added_later'       | :unknown
        402 | nil                          | :unknown
        403 | 'usage_not_allowed'          | :unknown
        403 | 'resolution_error'           | :unknown
        403 | 'no_billable_source_error'   | :unknown
        403 | nil                          | :unknown
        400 | nil                          | :unknown
        401 | nil                          | :unknown
        404 | nil                          | :unknown
        422 | nil                          | :unknown
        429 | nil                          | :unknown
        500 | nil                          | :unknown
        503 | nil                          | :unknown
      end

      with_them do
        before do
          stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
        end

        it 'maps the answer to one verdict and keeps the status and the reason verbatim', :aggregate_failures do
          expect(verdict.allowed?).to be(expected == :allowed)
          expect(verdict.blocked?).to be(expected == :blocked)
          expect(verdict.unknown?).to be(expected == :unknown)
          expect(verdict.status).to eq(status)
          expect(verdict.block_reason).to eq(block_reason)
        end
      end

      context 'when the request times out' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({})).to_timeout
        end

        it 'is unknown, with no status' do
          expect(verdict).to have_attributes(unknown?: true, allowed?: false, blocked?: false, status: nil)
        end
      end

      context 'when the transport fails' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({})).to_raise(Errno::ECONNREFUSED)
        end

        it 'is unknown, with no status' do
          expect(verdict).to have_attributes(unknown?: true, allowed?: false, blocked?: false, status: nil)
        end
      end

      context 'when a 402 body is not JSON' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({}))
            .to_return(status: 402, body: 'payment required', headers: { 'Content-Type' => 'text/plain' })
        end

        it 'is unknown, since the body carries no block_reason' do
          expect(verdict).to have_attributes(unknown?: true, status: 402, block_reason: nil)
        end
      end

      context 'when a 402 body is labelled JSON but does not parse' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({}))
            .to_return(status: 402, body: '{"block_reason":', headers: json_headers)
        end

        it 'is unknown, with no block_reason' do
          expect(verdict).to have_attributes(unknown?: true, status: 402, block_reason: nil)
        end
      end

      context 'when a 402 body is JSON that is not an object' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({}))
            .to_return(status: 402, body: '[]', headers: json_headers)
        end

        it 'is unknown, with no block_reason' do
          expect(verdict).to have_attributes(unknown?: true, status: 402, block_reason: nil)
        end
      end

      context 'when a 402 body is malformed XML' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({}))
            .to_return(status: 402, body: '<block_reason>', headers: { 'Content-Type' => 'application/xml' })
        end

        it 'is unknown, since the body carries no block_reason' do
          expect(verdict).to have_attributes(unknown?: true, status: 402, block_reason: nil)
        end
      end

      context 'when a 402 body is malformed CSV' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({}))
            .to_return(status: 402, body: 'a,"b', headers: { 'Content-Type' => 'text/csv' })
        end

        it 'is unknown, since the body carries no block_reason' do
          expect(verdict).to have_attributes(unknown?: true, status: 402, block_reason: nil)
        end
      end
    end

    describe 'the unknown-verdict policy', :saas_gitlab_com_subscriptions do
      where(:status, :block_reason, :alerting) do
        402 | 'no_billable_source_error' | false
        402 | 'community_plan_error'     | false
        402 | 'amazon_q_plan_error'      | false
        403 | 'no_billable_source_error' | false
        403 | 'community_plan_error'     | false
        403 | 'amazon_q_plan_error'      | false
        403 | 'resolution_error'         | true
        402 | 'a_reason_added_later'     | true
        403 | 'a_reason_added_later'     | true
        402 | nil                        | true
        403 | nil                        | true
        401 | nil                        | true
        404 | nil                        | true
        422 | nil                        | true
        429 | nil                        | true
        500 | nil                        | true
      end

      with_them do
        before do
          stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
        end

        it 'counts the answer toward the alert unless it is a namespace verdict', :aggregate_failures do
          expect(verdict.alerting?).to be(alerting)
          expect(verdict.namespace_verdict?).to be(!alerting)
        end
      end

      context 'when the request times out' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({})).to_timeout
        end

        it 'counts toward the alert' do
          expect(verdict.alerting?).to be(true)
        end
      end

      context 'when the transport fails' do
        before do
          stub_request(:get, resolve_url).with(query: hash_including({})).to_raise(Errno::ECONNREFUSED)
        end

        it 'counts toward the alert' do
          expect(verdict.alerting?).to be(true)
        end
      end

      context 'with a known verdict' do
        where(:status, :block_reason) do
          200 | nil
          402 | 'usage_not_allowed'
          402 | 'overage_terms_not_accepted'
        end

        with_them do
          before do
            stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
          end

          it 'never counts toward the alert' do
            expect(verdict.alerting?).to be(false)
          end
        end
      end
    end

    describe 'logging a failed call', :saas_gitlab_com_subscriptions do
      let(:logged) { [] }

      where(:status, :block_reason) do
        503 | nil
        403 | 'resolution_error'
        402 | 'community_plan_error'
      end

      with_them do
        before do
          %i[info warn error].each do |level|
            allow(logger).to receive(level) { |payload| logged << payload }
          end

          stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
        end

        it 'logs the status and the block_reason, and no request header', :aggregate_failures do
          verdict

          expect(logger).to have_received(:warn).with(
            hash_including(Labkit::Fields::HTTP_STATUS_CODE => status, block_reason: block_reason)
          )
          expect(logged.to_s).not_to include(Gitlab::SubscriptionPortal::SUBSCRIPTION_PORTAL_ADMIN_TOKEN)
          expect(logged.to_s).not_to include('X-Admin')
        end
      end
    end

    context 'on Self-Managed and Dedicated' do
      subject(:self_managed_verdict) { described_class.new.resolve }

      let(:instance_id) { 'f2a4c3d1-0b6e-4a8f-9c2d-7e5b1a3f9d40' }
      let(:license) { instance_double(::License, checksum: 'checksum-deadbeef') }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        stub_application_setting(uuid: instance_id)
        allow(::License).to receive(:current).and_return(license)
      end

      it 'is one GET carrying the self-managed realm, the instance, and the registry event and feature names',
        :aggregate_failures do
        request = stub_request(:get, resolve_url)
          .with(query: {
            'realm' => 'self-managed',
            'instance_id' => instance_id,
            'unique_instance_id' => instance_id,
            'event_type' => 'artifact_registry_component',
            'feature_qualified_name' => 'artifact_registry_component/v1',
            'instance_version' => Gitlab::VERSION
          })
          .to_return(status: 200, body: '{}', headers: json_headers)

        expect(self_managed_verdict.allowed?).to be(true)
        expect(request).to have_been_requested.once
      end

      it 'presents the license checksum and no CustomersDot admin credential', :aggregate_failures do
        stub_resolve(status: 200, body: {})

        self_managed_verdict

        expect(
          a_request(:get, resolve_url).with(
            query: hash_including({}),
            headers: { 'X-License-Token' => 'checksum-deadbeef' }
          )
        ).to have_been_made.once
        expect(
          a_request(:get, resolve_url).with(query: hash_including({})) do |req|
            req.headers.key?('X-Admin-Email') || req.headers.key?('X-Admin-Token')
          end
        ).not_to have_been_made
      end

      describe 'the verdict table and the unknown-verdict policy' do
        where(:status, :block_reason, :expected, :alerting) do
          200 | nil                          | :allowed | false
          402 | 'overage_terms_not_accepted' | :blocked | false
          402 | 'usage_not_allowed'          | :unknown | false
          401 | nil                          | :unknown | false
          402 | 'license_revoked'            | :unknown | false
          402 | 'instance_blocked'           | :unknown | false
          402 | 'no_billable_source_error'   | :unknown | false
          402 | 'resolution_error'           | :unknown | true
          402 | 'a_reason_added_later'       | :unknown | true
          422 | nil                          | :unknown | true
          503 | nil                          | :unknown | true
        end

        with_them do
          before do
            stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
          end

          it 'maps the answer to one verdict, keeps the status and the reason, and alerts only on a fault',
            :aggregate_failures do
            expect(self_managed_verdict.allowed?).to be(expected == :allowed)
            expect(self_managed_verdict.blocked?).to be(expected == :blocked)
            expect(self_managed_verdict.unknown?).to be(expected == :unknown)
            expect(self_managed_verdict.alerting?).to be(alerting)
            expect(self_managed_verdict.status).to eq(status)
            expect(self_managed_verdict.block_reason).to eq(block_reason)
          end
        end
      end

      describe 'logging a failed call' do
        let(:logged) { [] }

        where(:status, :block_reason) do
          503 | nil
          402 | 'resolution_error'
          402 | 'license_revoked'
        end

        with_them do
          before do
            %i[info warn error].each do |level|
              allow(logger).to receive(level) { |payload| logged << payload }
            end

            stub_resolve(status: status, body: block_reason ? { block_reason: block_reason } : {})
          end

          it 'logs the status and the block_reason, and no request header', :aggregate_failures do
            self_managed_verdict

            expect(logger).to have_received(:warn).with(
              hash_including(Labkit::Fields::HTTP_STATUS_CODE => status, block_reason: block_reason)
            )
            expect(logged.to_s).not_to include('checksum-deadbeef')
            expect(logged.to_s).not_to include('X-License-Token')
          end
        end
      end

      context 'when there is no license' do
        let(:license) { nil }

        it 'sends no request and returns an unknown verdict with no status', :aggregate_failures do
          stub_resolve(status: 200, body: {})

          expect(self_managed_verdict).to have_attributes(unknown?: true, status: nil, block_reason: nil)
          expect(a_request(:get, resolve_url).with(query: hash_including({}))).not_to have_been_made
        end

        it 'logs the failure with its error class' do
          self_managed_verdict

          expect(logger).to have_received(:warn).with(
            hash_including(
              Labkit::Fields::HTTP_STATUS_CODE => nil,
              Labkit::Fields::ERROR_TYPE => 'ArtifactRegistry::UsageLimitResolver::ResolveError'
            )
          )
        end
      end
    end
  end
end
