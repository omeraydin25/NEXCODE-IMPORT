# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::Resources::Namespaces, :aggregate_failures, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  include_context 'with an Artifact Registry resource'

  describe '#namespace' do
    let(:uuid) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }
    let(:namespace_url) { "#{base_url}/api/gitlab/v1/namespaces/#{uuid}" }

    let(:namespace_response) do
      {
        'id' => uuid,
        'slug' => 'my-group',
        'platform' => 'gitlab',
        'entity_type' => 'group',
        'entity_id' => '42',
        'status' => 'active',
        'created_at' => '2026-07-01T10:00:00Z'
      }
    end

    def stub_namespace_get(status:, body: '', headers: json_headers)
      stub_request(:get, namespace_url).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns 200 with a namespace body' do
      it 'issues a GET with the service credential and returns a Namespace', :aggregate_failures do
        request = stub_request(:get, namespace_url)
          .with(headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token })
          .to_return(status: 200, body: namespace_response.to_json, headers: json_headers)

        result = client.namespace(uuid: uuid)

        expect(result).to be_a(ArtifactRegistry::Namespace)
        expect(result.id).to eq(uuid)
        expect(result.status).to eq('active')
        expect(request).to have_been_requested
      end

      it 'does not consult the per-user token exchange', :aggregate_failures do
        stub_namespace_get(status: 200, body: namespace_response.to_json)

        client.namespace(uuid: uuid)

        expect(token_exchange).not_to have_received(:token_for)
      end
    end

    context 'when AR returns 404' do
      it 'returns nil and logs the uuid with the request identifiers, no credential', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_namespace_get(status: 404, body: error_envelope(request_id: 'req-404').to_json)

        expect(client.namespace(uuid: uuid)).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::ApiError),
          { url: base_url, uuid: uuid, correlation_id: anything, request_id: 'req-404', status: 404 }
        )
        expect(logged.to_s).not_to include(service_token)
      end

      it 'reads request_id from the X-Request-Id header when the 404 body is empty' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_namespace_get(status: 404, body: '', headers: json_headers.merge('X-Request-Id' => 'req-header-404'))

        expect(client.namespace(uuid: uuid)).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::ApiError), hash_including(request_id: 'req-header-404')
        )
      end
    end

    context 'when AR returns 400 for a non-canonical uuid spelling' do
      it 'raises ApiError carrying the 400 status' do
        stub_namespace_get(status: 400, body: error_envelope(code: 'invalid_argument').to_json)

        expect { client.namespace(uuid: uuid) }
          .to raise_error(described_class::ApiError) { |e| expect(e.status).to eq(400) }
      end
    end

    # url_encode neutralizes separators, but not a blank or dot segment: those
    # would rewrite the request path itself.
    context 'when the uuid is blank or a dot segment' do
      where(:bad_uuid) { ['', '..'] }

      with_them do
        it 'raises ArgumentError before any credential is obtained', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect { client.namespace(uuid: bad_uuid) }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
          expect(service_credential).not_to have_received(:token)
        end
      end
    end

    # A drift check that accepts an id-less body would report a namespace whose
    # every reader is nil as present.
    context 'when AR returns 200 without an id' do
      it 'raises UnavailableError rather than a namespace of nils', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_namespace_get(status: 200, body: '{}')

        expect { client.namespace(uuid: uuid) }
          .to raise_error(described_class::UnavailableError, /unexpected success response/)
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .with(anything, hash_including(uuid: uuid))
      end
    end

    context 'when AR returns a bodiless 401' do
      it 'raises AuthorizationError carrying the X-Request-Id header value', :aggregate_failures do
        stub_namespace_get(status: 401, body: '', headers: json_headers.merge('X-Request-Id' => 'req-header-401'))

        expect { client.namespace(uuid: uuid) }.to raise_error(described_class::AuthorizationError) do |e|
          expect(e.request_id).to eq('req-header-401')
        end
      end
    end

    context 'when the service credential is unconfigured' do
      let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

      it 'raises AuthorizationError and issues no request', :aggregate_failures do
        request = stub_request(:get, namespace_url)

        expect { client.namespace(uuid: uuid) }.to raise_error(described_class::AuthorizationError)
        expect(request).not_to have_been_requested
      end

      it 'raises a credential error naming no principal, since both paths share the guard' do
        expect { client.namespace(uuid: uuid) }
          .to raise_error(described_class::AuthorizationError, 'No Artifact Registry credential was obtained')
      end
    end
  end

  describe '#provision_namespace' do
    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }
    let(:namespaces_url) { "#{base_url}/api/gitlab/v1/namespaces" }

    let(:provision_args) do
      {
        slug: 'my-group', platform: 'gitlab', entity_type: 'group',
        entity_id: '01920000-0000-7000-8000-000000000042',
        billing_entity_type: 'namespace', billing_entity_id: '7'
      }
    end

    let(:namespace_response) do
      {
        'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
        'slug' => 'my-group',
        'platform' => 'gitlab',
        'entity_type' => 'group',
        'entity_id' => '01920000-0000-7000-8000-000000000042',
        'status' => 'active',
        'created_at' => '2026-07-01T10:00:00Z'
      }
    end

    let(:perform) { result }
    let(:http_method) { :post }
    let(:request_url) { namespaces_url }

    subject(:result) { client.provision_namespace(**provision_args) }

    def stub_provision(status:, body: '', headers: json_headers)
      stub_request(:post, namespaces_url).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns 201 with the created namespace' do
      it 'POSTs all six body fields with the service credential and returns a Namespace', :aggregate_failures do
        request = stub_request(:post, namespaces_url)
          .with(
            body: {
              slug: 'my-group', platform: 'gitlab', entity_type: 'group',
              entity_id: '01920000-0000-7000-8000-000000000042',
              billing_entity_type: 'namespace', billing_entity_id: '7'
            },
            headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token }
          )
          .to_return(status: 201, body: namespace_response.to_json, headers: json_headers)

        expect(result).to be_a(ArtifactRegistry::Namespace)
        expect(result.id).to eq('a1b2c3d4-0000-0000-0000-000000000000')
        expect(result.status).to eq('active')
        expect(request).to have_been_requested
      end
    end

    context 'when the caller passes billing_entity_id as an integer' do
      # billing_group.id is an Integer; AR's strict decoder rejects a JSON number
      # for this string-typed field, so the client serializes it as a string.
      it 'serializes billing_entity_id as a JSON string' do
        request = stub_request(:post, namespaces_url)
          .with(body: hash_including('billing_entity_id' => '7'))
          .to_return(status: 201, body: namespace_response.to_json, headers: json_headers)

        client.provision_namespace(**provision_args.merge(billing_entity_id: 7))

        expect(request).to have_been_requested
      end
    end

    context 'when AR returns 200 for an exact-anchor replay' do
      it 'returns the replayed Namespace, not distinguishing 200 from 201', :aggregate_failures do
        stub_provision(status: 200, body: namespace_response.to_json)

        expect(result).to be_a(ArtifactRegistry::Namespace)
        expect(result.id).to eq('a1b2c3d4-0000-0000-0000-000000000000')
      end
    end

    context 'when a required body field is blank' do
      where(:blank_field) do
        %i[slug platform entity_type entity_id billing_entity_type billing_entity_id]
      end

      with_them do
        it 'raises ArgumentError without obtaining a credential or issuing a request', :aggregate_failures do
          request = stub_request(:post, namespaces_url)

          expect { client.provision_namespace(**provision_args.merge(blank_field => '')) }
            .to raise_error(ArgumentError, /is required/)
          expect(service_credential).not_to have_received(:token)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when entity_id is not a UUID' do
      # entity_id is the organization UUID; AR stores it verbatim, so the caller
      # is the only guard against a non-UUID slipping in (e.g. an integer id).
      where(:bad_entity_id) { ['42', 'not-a-uuid', '01920000-0000-7000-8000', '01920000-0000-7000-8000-0000000000zz'] }

      with_them do
        it 'raises ArgumentError without obtaining a credential or issuing a request', :aggregate_failures do
          request = stub_request(:post, namespaces_url)

          expect { client.provision_namespace(**provision_args.merge(entity_id: bad_entity_id)) }
            .to raise_error(ArgumentError, /entity_id must be a UUID/)
          expect(service_credential).not_to have_received(:token)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when a success response body is absent or the wrong shape' do
      it_behaves_like 'rejecting an unexpected success body', status: 201, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '[]', body_class: 'Array'

      it 'rejects a 2xx Hash body carrying no id, rather than a namespace of nils' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_provision(status: 201, body: namespace_response.except('id').to_json)

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when AR returns a 409 conflict' do
      # 409 covers both slug-taken and anchor-replay-mismatch behind the single
      # `conflict` envelope code; status, not cause, separates it from 422.
      it 'raises ApiError carrying the 409 status, conflict code, and request_id', :aggregate_failures do
        stub_provision(status: 409,
          body: error_envelope(code: 'conflict', message: 'slug already taken', request_id: 'req-409').to_json)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(409)
          expect(error.code).to eq('conflict')
          expect(error.request_id).to eq('req-409')
        end
      end

      # AR answers both causes with the same code; ops/artifact-registry#383 tracks the fix.
      it 'surfaces an anchor mismatch identically to a taken slug' do
        mismatch = 'anchor already provisioned and the request body disagrees with the stored namespace'
        stub_provision(status: 409,
          body: error_envelope(code: 'conflict', message: mismatch, request_id: 'req-409').to_json)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.code).to eq('conflict')
        end
      end
    end

    context 'when AR returns a 422 validation error' do
      it 'raises ApiError carrying the 422 status, code, and request_id', :aggregate_failures do
        stub_provision(status: 422,
          body: error_envelope(code: 'unprocessable', message: 'entity_id is invalid', request_id: 'req-422').to_json)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(422)
          expect(error.code).to eq('unprocessable')
          expect(error.request_id).to eq('req-422')
        end
      end
    end

    context 'when AR returns another mapped error status' do
      where(:status, :error_class) do
        400 | described_class::ApiError
        413 | described_class::ApiError
        401 | described_class::AuthorizationError
        403 | described_class::AuthorizationError
        429 | described_class::UnavailableError
        500 | described_class::UnavailableError
        503 | described_class::UnavailableError
      end

      with_them do
        it 'follows the shared taxonomy and preserves the status', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_provision(status: status, body: error_envelope(request_id: 'req-mapped').to_json)

          expect { result }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when the service credential is unconfigured' do
      let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

      it 'raises AuthorizationError and issues no request', :aggregate_failures do
        request = stub_request(:post, namespaces_url)

        expect { client.provision_namespace(**provision_args) }
          .to raise_error(described_class::AuthorizationError)
        expect(request).not_to have_been_requested
      end
    end

    context 'when asserting credential isolation' do
      it 'calls the service provider, never the per-user exchange, and sends only the service token',
        :aggregate_failures do
        request = stub_request(:post, namespaces_url)
          .with(headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token })
          .to_return(status: 201, body: namespace_response.to_json, headers: json_headers)

        result

        expect(service_credential).to have_received(:token)
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).to have_been_requested
      end
    end

    context 'when a transport failure occurs on the POST' do
      it 'does not retry and issues the POST exactly once', :aggregate_failures do
        # A private service transport that reused a status/transport retry would
        # otherwise retry the POST with the suite still green, double-applying
        # provisioning; assert exactly one request.
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
        stub_request(:post, namespaces_url).to_timeout

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(a_request(:post, namespaces_url)).to have_been_made.once
      end
    end

    context 'when guarding the six-field provisioning body against every report surface' do
      # The body fields first exist in this method, so the redaction contract is
      # asserted here. entity_id's sentinel is a distinctive UUID rather than a
      # SENTINEL- string because it must satisfy the UUID guard.
      let(:sentinels) do
        {
          slug: 'SENTINEL-slug-xyz', platform: 'SENTINEL-platform-xyz',
          entity_type: 'SENTINEL-entitytype-xyz', entity_id: 'deadbeef-0000-7000-8000-00000000cafe',
          billing_entity_type: 'SENTINEL-billingtype-xyz', billing_entity_id: 'SENTINEL-billingid-xyz'
        }
      end

      # Keys any report context is allowed to carry. A leaked body field surfaces
      # either as a sentinel value or as an out-of-allowlist key, so both are
      # asserted, and a non-empty capture rules out a vacuous pass.
      report_context_keys = %i[url method correlation_id status request_id code].freeze

      define_method(:expect_no_sentinel) do |captured|
        expect(captured).not_to be_empty

        haystack = captured.map do |exception, context|
          [exception.message, exception.cause&.message, context].map(&:inspect).join(' ')
        end.join("\n")

        context_keys = captured.filter_map { |_exception, context| context }.flat_map(&:keys).uniq

        aggregate_failures 'no body field on any surface' do
          sentinels.each_value { |value| expect(haystack).not_to include(value) }
          expect(context_keys - report_context_keys).to be_empty
        end
      end

      shared_examples 'a failure outcome that leaks no body field' do
        it 'keeps every body field out of the terminal and per-attempt reports, including causes' do
          captured = []
          allow(Gitlab::ErrorTracking).to receive(:log_exception) { |exception, context| captured << [exception, context] }

          expect { client.provision_namespace(**sentinels) }.to raise_error(described_class::Error)

          # Without this the absence checks below pass vacuously for any
          # regression that stops sending the body fields at all.
          expect(a_request(:post, namespaces_url)
            .with { |req| sentinels.each_value.all? { |value| req.body.include?(value) } }).to have_been_made

          expect_no_sentinel(captured)
        end
      end

      context 'on a transport failure' do
        before do
          stub_request(:post, namespaces_url).to_raise(Faraday::ConnectionFailed.new('boom'))
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end

      context 'on a malformed success body' do
        before do
          stub_request(:post, namespaces_url)
            .to_return(status: 201, body: 'this-is-not-json', headers: json_headers)
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end

      context 'on a 429' do
        before do
          stub_request(:post, namespaces_url)
            .to_return(status: 429, body: error_envelope.to_json, headers: json_headers)
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end

      context 'on a 5xx' do
        before do
          stub_request(:post, namespaces_url)
            .to_return(status: 503, body: error_envelope.to_json, headers: json_headers)
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end
    end
  end

  describe 'namespace condition methods' do
    let(:uuid) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }

    let(:namespace_response) do
      {
        'id' => uuid,
        'slug' => 'my-group',
        'platform' => 'gitlab',
        'entity_type' => 'group',
        'entity_id' => '42',
        'status' => 'active',
        'created_at' => '2026-07-01T10:00:00Z'
      }
    end

    shared_examples 'a namespace condition method' do |method:, action:|
      let(:condition_url) { "#{base_url}/api/gitlab/v1/namespaces/#{uuid}/#{action}" }

      subject(:result) { client.public_send(method, uuid: uuid) }

      def stub_condition(status:, body: '', headers: json_headers)
        stub_request(:post, condition_url).to_return(status: status, body: body, headers: headers)
      end

      context 'when AR returns 200 with the updated namespace' do
        it "POSTs to the #{action} path with the service credential and no body, returning a Namespace",
          :aggregate_failures do
          request = stub_request(:post, condition_url)
            .with(
              headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token }
            ) { |req| req.body.empty? }
            .to_return(status: 200, body: namespace_response.to_json, headers: json_headers)

          expect(result).to be_a(ArtifactRegistry::Namespace)
          expect(result.id).to eq(uuid)
          expect(result.status).to eq('active')
          expect(request).to have_been_requested
        end

        it 'sends no Content-Type, so AR sees no body rather than an empty JSON object', :aggregate_failures do
          stub_condition(status: 200, body: namespace_response.to_json)

          result

          expect(a_request(:post, condition_url).with { |req| !req.headers.key?('Content-Type') })
            .to have_been_made
        end

        it 'does not consult the per-user token exchange' do
          stub_condition(status: 200, body: namespace_response.to_json)

          result

          expect(token_exchange).not_to have_received(:token_for)
        end

        it 'calls the service credential provider' do
          stub_condition(status: 200, body: namespace_response.to_json)

          result

          expect(service_credential).to have_received(:token)
        end
      end

      context 'when AR answers a replay with 200 and a status that outranks this condition' do
        it 'returns the namespace with the status AR derived, as for any 200', :aggregate_failures do
          stub_condition(status: 200, body: namespace_response.merge('status' => 'blocked').to_json)

          expect(result).to be_a(ArtifactRegistry::Namespace)
          expect(result.status).to eq('blocked')
        end
      end

      context 'when AR returns 200 without an id' do
        it 'raises UnavailableError rather than a namespace of nils', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_condition(status: 200, body: namespace_response.except('id').to_json)

          expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
          expect(Gitlab::ErrorTracking).to have_received(:log_exception)
            .with(anything, hash_including(uuid: uuid))
        end
      end

      context 'when the transport fails' do
        it 'attributes the terminal report to the namespace uuid', :aggregate_failures do
          captured = []
          allow(Gitlab::ErrorTracking).to receive(:log_exception) { |_e, context| captured << context }
          stub_request(:post, condition_url).to_raise(Faraday::ConnectionFailed.new('boom'))

          expect { result }.to raise_error(described_class::UnavailableError)
          expect(captured).to include(hash_including(uuid: uuid))
        end
      end

      context 'when AR returns a mapped ApiError status' do
        where(:status) { [400, 404, 413] }

        with_them do
          it 'raises ApiError carrying the status' do
            stub_condition(status: status, body: error_envelope(request_id: 'req-cond').to_json)

            expect { result }.to raise_error(described_class::ApiError) do |error|
              expect(error.status).to eq(status)
              expect(error.request_id).to eq('req-cond')
            end
          end
        end
      end

      context 'when AR returns another status from the shared taxonomy' do
        where(:status, :error_class) do
          401 | described_class::AuthorizationError
          403 | described_class::AuthorizationError
          429 | described_class::UnavailableError
          503 | described_class::UnavailableError
        end

        with_them do
          it 'follows the shared mapping and preserves the status', :aggregate_failures do
            allow(Gitlab::ErrorTracking).to receive(:log_exception)
            stub_condition(status: status, body: error_envelope.to_json)

            expect { result }.to raise_error(error_class) do |error|
              expect(error.status).to eq(status)
            end
          end
        end
      end

      context 'when the service credential is unconfigured' do
        let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

        it 'raises AuthorizationError and issues no request', :aggregate_failures do
          request = stub_request(:post, condition_url)

          expect { client.public_send(method, uuid: uuid) }
            .to raise_error(described_class::AuthorizationError)
          expect(request).not_to have_been_requested
        end
      end

      # Call-site encoding escapes separators; a blank or dot segment is what
      # would rewrite the request path itself.
      context 'when the uuid is blank or a dot segment' do
        where(:bad_uuid) { ['', '..'] }

        with_them do
          it 'raises ArgumentError before any credential is obtained or request issued', :aggregate_failures do
            request = stub_request(:post, %r{#{Regexp.escape(base_url)}})

            expect { client.public_send(method, uuid: bad_uuid) }.to raise_error(ArgumentError)
            expect(request).not_to have_been_requested
            expect(service_credential).not_to have_received(:token)
          end
        end
      end

      context 'when a transport failure occurs on the POST' do
        it 'does not retry and issues the POST exactly once', :aggregate_failures do
          stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
          stub_request(:post, condition_url).to_timeout

          expect { result }.to raise_error(described_class::UnavailableError)
          expect(a_request(:post, condition_url)).to have_been_made.once
        end
      end
    end

    it_behaves_like 'a namespace condition method', method: :disable_namespace, action: 'disable'
    it_behaves_like 'a namespace condition method', method: :enable_namespace, action: 'enable'
    it_behaves_like 'a namespace condition method', method: :suspend, action: 'suspend'
    it_behaves_like 'a namespace condition method', method: :unsuspend, action: 'unsuspend'
    it_behaves_like 'a namespace condition method', method: :limit_block, action: 'limit_block'
    it_behaves_like 'a namespace condition method', method: :unlimit_block, action: 'unlimit_block'

    it 'exposes no block/unblock methods', :aggregate_failures do
      %i[block unblock block_namespace unblock_namespace].each do |method|
        expect(client).not_to respond_to(method)
      end
    end
  end

  describe '#reanchor_billing_anchor' do
    let(:uuid) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }
    let(:billing_anchor_url) { "#{base_url}/api/gitlab/v1/namespaces/#{uuid}/billing_anchor" }

    let(:reanchor_args) do
      { uuid: uuid, billing_entity_type: 'top_level_group', billing_entity_id: 42, actor_user_id: 7 }
    end

    let(:namespace_response) do
      {
        'id' => uuid,
        'slug' => 'my-group',
        'platform' => 'gitlab',
        'entity_type' => 'organization',
        'entity_id' => '01920000-0000-7000-8000-000000000042',
        'status' => 'active',
        'created_at' => '2026-07-01T10:00:00Z'
      }
    end

    let(:perform) { result }
    let(:http_method) { :post }
    let(:request_url) { billing_anchor_url }

    subject(:result) { client.reanchor_billing_anchor(**reanchor_args) }

    def stub_reanchor(status:, body: '', headers: json_headers)
      stub_request(:post, billing_anchor_url).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns 200 with the namespace' do
      it 'POSTs the pair and the actor as strings with the service credential and returns a Namespace',
        :aggregate_failures do
        request = stub_request(:post, billing_anchor_url)
          .with(
            body: { billing_entity_type: 'top_level_group', billing_entity_id: '42', actor_user_id: '7' },
            headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token }
          )
          .to_return(status: 200, body: namespace_response.to_json, headers: json_headers)

        expect(result).to be_a(ArtifactRegistry::Namespace)
        expect(result.id).to eq(uuid)
        expect(result.status).to eq('active')
        expect(request).to have_been_requested
      end

      it 'sends no field beyond the pair and the actor, since AR refuses an unknown field' do
        stub_reanchor(status: 200, body: namespace_response.to_json)

        result

        sent_only_the_three_fields = ->(req) do
          Gitlab::Json::SafeParser.parse(req.body).keys.sort == %w[actor_user_id billing_entity_id billing_entity_type]
        end

        expect(a_request(:post, billing_anchor_url).with(&sent_only_the_three_fields)).to have_been_made
      end

      it 'calls the service provider, never the per-user exchange', :aggregate_failures do
        stub_reanchor(status: 200, body: namespace_response.to_json)

        result

        expect(service_credential).to have_received(:token)
        expect(token_exchange).not_to have_received(:token_for)
      end
    end

    context 'when AR answers a request carrying the stored pair with the no-op 200' do
      it 'returns the namespace, as for any 200', :aggregate_failures do
        stub_reanchor(status: 200, body: namespace_response.merge('status' => 'deleted').to_json)

        expect(result).to be_a(ArtifactRegistry::Namespace)
        expect(result.status).to eq('deleted')
      end
    end

    context 'when a success response body is absent or the wrong shape' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '[]', body_class: 'Array'

      it 'rejects a 200 Hash body carrying no id, rather than a namespace of nils' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_reanchor(status: 200, body: namespace_response.except('id').to_json)

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when AR refuses the request' do
      where(:status, :code, :error_class) do
        400 | 'bad_request'          | described_class::ApiError
        404 | 'not_found'            | described_class::ApiError
        422 | 'unprocessable_entity' | described_class::ApiError
      end

      with_them do
        it 'raises the mapped error carrying the status, the envelope code, and the request_id',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_reanchor(status: status, body: error_envelope(code: code, request_id: 'req-reanchor').to_json)

          expect { result }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.code).to eq(code)
            expect(error.request_id).to eq('req-reanchor')
          end
        end
      end
    end

    context 'when AR returns a bodiless 401' do
      it 'raises AuthorizationError carrying the X-Request-Id header value and reports it once',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_reanchor(status: 401, body: '', headers: json_headers.merge('X-Request-Id' => 'req-header-401'))

        expect { result }.to raise_error(described_class::AuthorizationError) do |error|
          expect(error.request_id).to eq('req-header-401')
        end
        expect_auth_failure_reported_once(401)
      end
    end

    context 'when AR returns another status from the shared taxonomy' do
      where(:status, :error_class) do
        401 | described_class::AuthorizationError
        403 | described_class::AuthorizationError
        413 | described_class::ApiError
        429 | described_class::UnavailableError
        500 | described_class::UnavailableError
        503 | described_class::UnavailableError
      end

      with_them do
        it 'follows the shared mapping and preserves the status', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_reanchor(status: status, body: error_envelope.to_json)

          expect { result }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when the service credential is unconfigured' do
      let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

      it 'raises AuthorizationError and issues no request', :aggregate_failures do
        request = stub_request(:post, billing_anchor_url)

        expect { result }.to raise_error(described_class::AuthorizationError)
        expect(request).not_to have_been_requested
      end
    end

    context 'when the uuid is blank or a dot segment' do
      where(:bad_uuid) { ['', '..'] }

      with_them do
        it 'raises ArgumentError before any credential is obtained or request issued', :aggregate_failures do
          request = stub_request(:post, %r{#{Regexp.escape(base_url)}})

          expect { client.reanchor_billing_anchor(**reanchor_args.merge(uuid: bad_uuid)) }
            .to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
          expect(service_credential).not_to have_received(:token)
        end
      end
    end

    context 'when a body field is missing' do
      where(:missing_field) { %i[billing_entity_type billing_entity_id actor_user_id] }

      with_them do
        it 'raises ArgumentError before any credential is obtained or request issued', :aggregate_failures do
          request = stub_request(:post, %r{#{Regexp.escape(base_url)}})

          expect { client.reanchor_billing_anchor(**reanchor_args.merge(missing_field => nil)) }
            .to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
          expect(service_credential).not_to have_received(:token)
        end
      end
    end

    context 'when a transport failure occurs on the POST' do
      it 'does not retry and issues the POST exactly once', :aggregate_failures do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
        stub_request(:post, billing_anchor_url).to_timeout

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(a_request(:post, billing_anchor_url)).to have_been_made.once
      end

      it 'attributes the terminal report to the namespace uuid' do
        captured = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |_e, context| captured << context }
        stub_request(:post, billing_anchor_url).to_raise(Faraday::ConnectionFailed.new('boom'))

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(captured).to include(hash_including(uuid: uuid))
      end
    end

    context 'when guarding the body fields against every report surface' do
      let(:reanchor_args) do
        {
          uuid: uuid, billing_entity_type: 'SENTINEL-billingtype-xyz', billing_entity_id: 918_273_645,
          actor_user_id: 564_738_291
        }
      end

      shared_examples 'a failure outcome that leaks no body field' do
        it 'keeps the pair and the actor out of the terminal and per-attempt reports, including causes',
          :aggregate_failures do
          captured = []
          allow(Gitlab::ErrorTracking).to receive(:log_exception) { |exception, context| captured << [exception, context] }

          expect { result }.to raise_error(described_class::Error)

          sentinels = %w[SENTINEL-billingtype-xyz 918273645 564738291]
          expect(a_request(:post, billing_anchor_url)
            .with { |req| sentinels.all? { |value| req.body.include?(value) } }).to have_been_made

          haystack = captured.map do |exception, context|
            [exception.message, exception.cause&.message, context].map(&:inspect).join(' ')
          end.join("\n")

          expect(captured).not_to be_empty
          sentinels.each { |value| expect(haystack).not_to include(value) }
        end
      end

      context 'on a transport failure' do
        before do
          stub_request(:post, billing_anchor_url).to_raise(Faraday::ConnectionFailed.new('boom'))
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end

      context 'on a 5xx' do
        before do
          stub_reanchor(status: 503, body: error_envelope.to_json)
        end

        it_behaves_like 'a failure outcome that leaks no body field'
      end
    end
  end

  describe '#namespace_details' do
    subject(:result) { client.namespace_details(slug: slug) }

    let(:namespace_details_url) { "#{base_url}/api/v1/#{slug}/namespace" }
    let(:namespace_details_response) { { 'slug' => slug, 'created_at' => '2026-07-01T10:00:00Z' } }

    def stub_namespace_details_get(status:, body: '', query: nil)
      stub = stub_request(:get, namespace_details_url)
      stub = stub.with(query: query) if query

      stub.to_return(status: status, body: body, headers: json_headers)
    end

    context 'when AR returns 200 with a namespace body' do
      it 'issues a GET to the per-user namespace path and returns a NamespaceDetails', :aggregate_failures do
        request = stub_namespace_details_get(status: 200, body: namespace_details_response.to_json)

        expect(result).to be_a(ArtifactRegistry::NamespaceDetails)
        expect(result.slug).to eq(slug)
        expect(result.created_at).to eq(DateTime.iso8601('2026-07-01T10:00:00Z'))
        expect(request).to have_been_requested
      end

      it 'acquires the credential for the current user and attaches it as a Bearer header, no service header',
        :aggregate_failures do
        stub_namespace_details_get(status: 200, body: namespace_details_response.to_json)

        result

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, namespace_details_url).with(headers: { 'Authorization' => "Bearer #{token}" }))
          .to have_been_made
        expect(
          a_request(:get, namespace_details_url)
            .with { |req| req.headers.key?(ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER) }
        ).not_to have_been_made
      end

      it 'sends no include_permissions and exposes nil permissions by default, whatever the body carries',
        :aggregate_failures do
        stub_namespace_details_get(
          status: 200, body: namespace_details_response.merge('permissions' => namespace_permissions).to_json
        )

        expect(result.permissions).to be_nil
        expect(a_request(:get, namespace_details_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'with include_permissions: true' do
      subject(:result) { client.namespace_details(slug: slug, include_permissions: true) }

      def stub_namespace_details_with_permissions(body)
        stub_namespace_details_get(status: 200, body: body.to_json, query: { include_permissions: 'true' })
      end

      it 'sends include_permissions=true and exposes the namespace verdicts, stamped with the read and slug',
        :aggregate_failures do
        request = stub_namespace_details_with_permissions(
          namespace_details_response.merge('permissions' => namespace_permissions)
        )

        permissions = result.permissions

        expect(request).to have_been_requested
        expect(permissions).to be_a(ArtifactRegistry::Permissions::Verdicts)
        expect(permissions).to be_complete
        expect(permissions.allowed?('create_repository')).to be(true)
        expect(permissions.allowed?('delete_repository')).to be(false)
        expect(permissions.allowed?('read_artifact')).to be(false)
        expect(permissions.read).to eq(:namespace_details)
        expect(permissions.slug).to eq(slug)
      end

      it 'drops an action the namespace set does not name and reports a missing one as incomplete',
        :aggregate_failures do
        served = namespace_permissions.except('create_repository').merge('read_artifact' => true)
        stub_namespace_details_with_permissions(namespace_details_response.merge('permissions' => served))

        permissions = result.permissions

        expect(permissions).not_to be_complete
        expect(permissions.missing_actions).to eq(%w[create_repository])
        expect(permissions.allowed?('read_artifact')).to be(false)
      end

      it 'exposes an absent verdict carrying the read and slug when the body has no permissions object',
        :aggregate_failures do
        stub_namespace_details_with_permissions(namespace_details_response)

        permissions = result.permissions

        expect(permissions).to be_absent
        expect(permissions.read).to eq(:namespace_details)
        expect(permissions.slug).to eq(slug)
        expect(result.slug).to eq(slug)
      end

      it 'treats a permissions value that is not an object as absent' do
        stub_namespace_details_with_permissions(namespace_details_response.merge('permissions' => [true]))

        expect(result.permissions).to be_absent
      end
    end

    context 'when AR returns 404 (the slug did not resolve to a namespace)' do
      before do
        stub_namespace_details_get(
          status: 404,
          body: error_envelope(code: 'not_found', message: 'namespace not found', request_id: 'req-404').to_json
        )
      end

      it 'returns nil rather than raising' do
        expect(result).to be_nil
      end

      it 'logs the envelope, so a slug that drifted from AR is still diagnosable' do
        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(described_class::ApiError),
            hash_including(url: base_url, slug: slug)) do |error, _context|
          expect(error.status).to eq(404)
          expect(error.code).to eq('not_found')
          expect(error.request_id).to eq('req-404')
        end

        result
      end

      it 'returns nil even when the 404 body is empty' do
        stub_namespace_details_get(status: 404)

        expect(result).to be_nil
      end
    end

    context 'when AR returns 204 on a body-expecting call' do
      let(:perform) { result }
      let(:http_method) { :get }
      let(:request_url) { namespace_details_url }

      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when the slug contains path separators' do
      let(:slug) { 'grp/x' }

      it 'percent-encodes the slug segment so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/grp%2Fx/namespace")
          .to_return(status: 200, body: namespace_details_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/namespace")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when AR returns 200 with a hollow body' do
      # Deliberate: consumers fail closed on absent verdicts, so a hollow body is a present object
      # with nil readers, not a raise. Pinned so a later reviewer does not "correct" it to raise.
      it 'returns a present NamespaceDetails whose readers are nil', :aggregate_failures do
        stub_namespace_details_get(status: 200, body: '{}')

        expect(result).to be_a(ArtifactRegistry::NamespaceDetails)
        expect(result.slug).to be_nil
        expect(result.created_at).to be_nil
        expect(result.permissions).to be_nil
      end
    end

    context 'when the slug is blank or a bare dot-segment' do
      where(:slug) { ['', '..'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end
  end

  describe '#namespace_statistics' do
    let(:http_method) { :get }
    let(:request_url) { "#{base_url}/api/v1/#{slug}/statistics" }

    let(:statistics_response) do
      {
        'repositories_count' => 7,
        'deduplicated_size_bytes' => 987_654,
        'components_count' => 42,
        'downloads_count' => 0
      }
    end

    def perform
      client.namespace_statistics(slug: slug)
    end

    it 'reads the namespace statistics path with no query and returns the two exposed figures',
      :aggregate_failures do
      request = stub_request(:get, request_url)
        .with(query: {})
        .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)

      result = perform

      expect(request).to have_been_requested
      expect(result).to be_a(ArtifactRegistry::NamespaceStatistics)
      expect(result.repositories_count).to eq(7)
      expect(result.deduplicated_size_bytes).to eq(987_654)
    end

    context 'when handling the credential' do
      let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'svc') }

      it 'sends the per-user token as a Bearer header and no service-token header, never in the URI',
        :aggregate_failures do
        stub_request(:get, request_url)
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)

        perform

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, request_url).with(headers: { 'Authorization' => "Bearer #{token}" }))
          .to have_been_made
        expect(
          a_request(:get, request_url)
            .with { |req| req.headers.key?(ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER) }
        ).not_to have_been_made
        expect(a_request(:get, request_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
        expect(service_credential).not_to have_received(:token)
      end
    end

    context 'when AR answers 404 (the slug did not resolve to a namespace)' do
      it 'returns nil and logs the envelope, so a slug that drifted from AR is still diagnosable',
        :aggregate_failures do
        stub_request(:get, request_url).to_return(
          status: 404,
          body: error_envelope(code: 'not_found', request_id: 'req-404').to_json,
          headers: json_headers
        )

        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(described_class::ApiError),
            hash_including(url: base_url, slug: slug)) do |error, _context|
          expect(error.status).to eq(404)
          expect(error.code).to eq('not_found')
          expect(error.request_id).to eq('req-404')
        end

        expect(perform).to be_nil
      end

      it 'logs the request path, so it is distinguishable from the repositories 404 the same slug triggers' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url).to_return(status: 404, body: '', headers: json_headers)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::ApiError),
          hash_including(path: "api/v1/#{slug}/statistics")
        )
      end

      context 'when the 404 body carries no envelope' do
        where(:body) { ['', 'not json'] }

        with_them do
          it 'returns nil' do
            allow(Gitlab::ErrorTracking).to receive(:log_exception)
            stub_request(:get, request_url).to_return(status: 404, body: body, headers: json_headers)

            expect(perform).to be_nil
          end
        end
      end

      it 'reads request_id from the X-Request-Id header when the 404 body carries no envelope',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url)
          .to_return(status: 404, body: '', headers: json_headers.merge('X-Request-Id' => 'req-header-404'))

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::ApiError), hash_including(request_id: 'req-header-404')
        )
      end
    end

    context 'when the namespace has never held a repository' do
      it 'reads every figure zero as a figure rather than an absence', :aggregate_failures do
        body = statistics_response.merge('repositories_count' => 0, 'deduplicated_size_bytes' => 0)
        stub_request(:get, request_url).to_return(status: 200, body: body.to_json, headers: json_headers)

        result = perform

        expect(result.repositories_count).to eq(0)
        expect(result.deduplicated_size_bytes).to eq(0)
      end
    end

    context 'when AR answers 200 with a body missing a required key' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}',
        body_class: 'Hash', label: 'neither key'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"repositories_count":7}',
        body_class: 'Hash', label: 'no deduplicated_size_bytes key'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"deduplicated_size_bytes":1}',
        body_class: 'Hash', label: 'no repositories_count key'
    end

    context 'when AR answers 200 with a present key whose figure is null' do
      # The guard refuses an absent key, not a null value: a present figure passes to the value
      # object, which decides what a null means, so this must not be tightened to reject null.
      where(:body) do
        [
          '{"repositories_count":null,"deduplicated_size_bytes":5}',
          '{"repositories_count":5,"deduplicated_size_bytes":null}'
        ]
      end

      with_them do
        it 'returns the value object rather than refusing the body', :aggregate_failures do
          stub_request(:get, request_url).to_return(status: 200, body: body, headers: json_headers)

          expect(perform).to be_a(ArtifactRegistry::NamespaceStatistics)
        end
      end
    end

    context 'when AR answers with a mapped error status other than 404' do
      where(:status, :error_class) do
        401 | described_class::AuthorizationError
        403 | described_class::AuthorizationError
        429 | described_class::UnavailableError
        500 | described_class::UnavailableError
        503 | described_class::UnavailableError
        501 | described_class::UnavailableError
        400 | described_class::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope request_id and status',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(
            status: status, body: error_envelope(request_id: 'req-stats-id').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-stats-id')
          end
        end
      end
    end

    context 'when the body carries only the two figures this client reads' do
      it 'returns the statistics rather than refusing a body without the consumerless keys',
        :aggregate_failures do
        body = { 'repositories_count' => 7, 'deduplicated_size_bytes' => 987_654 }
        stub_request(:get, request_url).to_return(status: 200, body: body.to_json, headers: json_headers)

        result = perform

        expect(result).to be_a(ArtifactRegistry::NamespaceStatistics)
        expect(result.repositories_count).to eq(7)
        expect(result.deduplicated_size_bytes).to eq(987_654)
      end
    end

    context 'when a transport failure occurs on the GET' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries once and raises UnavailableError', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '["oops"]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when slug is blank or a bare dot-segment' do
      where(:slug) { ['', '..'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}}).to_return(
            status: 200, body: statistics_response.to_json, headers: json_headers
          )

          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the slug contains path separators' do
      let(:slug) { 'grp/x' }

      it 'percent-encodes the slug segment so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/grp%2Fx/statistics")
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/statistics")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#verify_repositories' do
    subject(:result) do
      client.verify_repositories(namespace_id: namespace_id, repository_ids: repository_ids)
    end

    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }
    let(:namespace_id) { Gitlab::Utils.uuid_v7 }
    let(:repository_ids) { [Gitlab::Utils.uuid_v7, Gitlab::Utils.uuid_v7] }
    let(:verifications_url) { "#{base_url}/api/gitlab/v1/namespaces/#{namespace_id}/repositories/verifications" }

    context 'when every id belongs (204)' do
      it 'posts the batch with the service credential and returns an empty array', :aggregate_failures do
        request = stub_request(:post, verifications_url)
          .with(
            body: { repository_ids: repository_ids }.to_json,
            headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token }
          )
          .to_return(status: 204)

        expect(result).to eq([])
        expect(request).to have_been_requested
        expect(token_exchange).not_to have_received(:token_for)
      end
    end

    context 'when AR answers a 2xx that is not 204' do
      it 'refuses rather than reading it as an all-belong verdict' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:post, verifications_url)
          .to_return(status: 200, body: {}.to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected status/)
      end
    end

    # namespace_id is spent on the AR URL and never written to IAM, so it is
    # held to what AR accepts rather than the UUIDv7 rule IAM imposes.
    context 'when the namespace id is a canonical UUID of another version' do
      let(:namespace_id) { SecureRandom.uuid }

      it 'issues the request rather than rejecting the id', :aggregate_failures do
        request = stub_request(:post, verifications_url).to_return(status: 204)

        expect(result).to eq([])
        expect(request).to have_been_requested
      end
    end

    context 'when some ids fail verification (422)' do
      it 'returns the failing ids from error.details' do
        body = {
          error: {
            code: 'unprocessable_entity',
            message: 'one or more repository ids do not identify a repository in this namespace',
            details: { repository_ids: [repository_ids.first] }
          }
        }
        stub_request(:post, verifications_url).to_return(status: 422, body: body.to_json, headers: json_headers)

        expect(result).to eq([repository_ids.first])
      end
    end

    context 'when a 422 names ids the caller never submitted' do
      it 'drops the extras and returns only the submitted ids', :aggregate_failures do
        stray = Gitlab::Utils.uuid_v7
        body = {
          error: {
            code: 'unprocessable_entity',
            message: 'one or more repository ids do not identify a repository in this namespace',
            details: { repository_ids: [repository_ids.first, stray] }
          }
        }
        stub_request(:post, verifications_url).to_return(status: 422, body: body.to_json, headers: json_headers)

        expect(result).to eq([repository_ids.first])
        expect(result).not_to include(stray)
      end

      it 'raises UnavailableError when every named id is a stray' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        body = {
          error: {
            code: 'unprocessable_entity',
            message: 'one or more repository ids do not identify a repository in this namespace',
            details: { repository_ids: [Gitlab::Utils.uuid_v7] }
          }
        }
        stub_request(:post, verifications_url).to_return(status: 422, body: body.to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError, /unreadable verification failure/)
      end
    end

    context 'when a 422 carries no failing ids' do
      it 'raises UnavailableError rather than inventing a verdict' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:post, verifications_url)
          .to_return(status: 422, body: error_envelope(code: 'unprocessable_entity').to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError, /unreadable verification failure/)
      end
    end

    context 'when the namespace is unknown (404)' do
      it 'raises ApiError' do
        stub_request(:post, verifications_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::ApiError) { |e| expect(e.status).to eq(404) }
      end
    end

    context 'when AR is failing (500)' do
      it 'raises UnavailableError and reports the namespace under an allowlisted key', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:post, verifications_url)
          .to_return(status: 500, body: error_envelope.to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError)
        # ErrorReporter slices context to ALLOWED_CONTEXT_KEYS, so a key outside
        # that set names the namespace nowhere in the report.
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::UnavailableError), hash_including(uuid: namespace_id)
        )
      end
    end

    context 'when no functional service credential is wired' do
      let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

      it 'raises AuthorizationError without issuing a request', :aggregate_failures do
        request = stub_request(:post, verifications_url).to_return(status: 204)

        expect { result }.to raise_error(described_class::AuthorizationError)
        expect(request).not_to have_been_requested
      end
    end

    context 'with invalid caller input' do
      it 'rejects a non-canonical namespace id without a request' do
        expect do
          client.verify_repositories(namespace_id: namespace_id.upcase, repository_ids: repository_ids)
        end.to raise_error(ArgumentError, /namespace_id/)
      end

      it 'rejects an empty batch without a request' do
        expect do
          client.verify_repositories(namespace_id: namespace_id, repository_ids: [])
        end.to raise_error(ArgumentError, /between 1 and/)
      end

      it 'rejects an oversized batch without a request' do
        ids = Array.new(described_class::MAX_VERIFICATION_BATCH + 1) { Gitlab::Utils.uuid_v7 }

        expect do
          client.verify_repositories(namespace_id: namespace_id, repository_ids: ids)
        end.to raise_error(ArgumentError, /between 1 and/)
      end

      it 'rejects a non-canonical repository id without a request' do
        expect do
          client.verify_repositories(namespace_id: namespace_id, repository_ids: [repository_ids.first.upcase])
        end.to raise_error(ArgumentError, /repository_ids/)
      end
    end
  end

  def namespace_permissions
    ArtifactRegistry::Permissions::Verdicts::NAMESPACE_ACTIONS.index_with(true).merge('delete_repository' => false)
  end
end
