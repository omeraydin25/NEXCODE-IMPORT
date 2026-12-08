# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::Client, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let(:base_url) { 'https://artifact-registry.example.test' }
  let(:slug) { 'my-group' }
  let(:name) { 'my-repo' }
  let(:token) { 'ar-bootstrap-token-value' }
  let(:jwt_credential) { 'fake-jwt-header-segment.fake-jwt-payload-segment.fake-jwt-signature-segment' }
  let(:current_user) { instance_double(User) }
  let(:token_exchange) { instance_double(ArtifactRegistry::TokenExchange, token_for: token) }
  let(:json_headers) { { 'Content-Type' => 'application/json' } }

  let(:client) do
    described_class.new(base_url: base_url, current_user: current_user, token_exchange: token_exchange)
  end

  let(:repository_url) { "#{base_url}/api/v1/#{slug}/repositories/#{name}" }
  let(:repositories_url) { "#{base_url}/api/v1/#{slug}/repositories" }

  let(:retry_options) do
    ArtifactRegistry::Transport::RETRY_OPTIONS.merge(interval: 0, interval_randomness: 0, backoff_factor: 0)
  end

  let(:next_cursor) { 'eyJpZCI6MjB9' }
  let(:prev_cursor) { 'eyJpZCI6MTB9' }

  let(:repository_response) do
    {
      'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
      'name' => name,
      'format' => 'maven',
      'kind' => 'hosted',
      'visibility' => 'private',
      'description' => 'A hosted Maven repository',
      'artifacts_count' => 12,
      'downloads_count' => 340,
      'size_bytes' => 987_654,
      'created_at' => '2026-07-01T10:00:00Z',
      'last_updated_at' => '2026-07-02T11:30:00Z',
      'created_by' => '101',
      'updated_by' => '202'
    }
  end

  describe 'error constants' do
    # inherit: false, because Resources::Base includes Errors and inherited lookup passes without an alias.
    it 'aliases each error to its Errors class on the client itself', :aggregate_failures do
      error_names = ArtifactRegistry::Errors.constants.select do |name|
        ArtifactRegistry::Errors.const_get(name, false) <= ArtifactRegistry::Errors::Error
      end

      expect(error_names).to include(:InvalidSigningKeyError)

      error_names.each do |name|
        expect(described_class.const_get(name, false)).to equal(ArtifactRegistry::Errors.const_get(name, false))
      end
    end
  end

  describe 'forwarding to the resources' do
    let(:transport) { instance_double(ArtifactRegistry::Transport) }
    let(:reporting) { instance_double(ArtifactRegistry::Reporting) }
    let(:artifacts) { instance_double(ArtifactRegistry::Resources::Artifacts) }
    let(:upstreams) { instance_double(ArtifactRegistry::Resources::Upstreams) }
    let(:namespaces) { instance_double(ArtifactRegistry::Resources::Namespaces) }
    let(:rpm_signing_keys) { instance_double(ArtifactRegistry::Resources::RpmSigningKeys) }
    let(:debian_signing_keys) { instance_double(ArtifactRegistry::Resources::DebianSigningKeys) }

    before do
      allow(ArtifactRegistry::Reporting).to receive(:new).and_return(reporting)
      allow(ArtifactRegistry::Transport).to receive(:new).and_return(transport)
      allow(ArtifactRegistry::Resources::Artifacts).to receive(:new)
        .with(transport: transport, reporting: reporting).and_return(artifacts)
      allow(ArtifactRegistry::Resources::Upstreams).to receive(:new)
        .with(transport: transport, reporting: reporting).and_return(upstreams)
      allow(ArtifactRegistry::Resources::Namespaces).to receive(:new)
        .with(transport: transport, reporting: reporting).and_return(namespaces)
      allow(ArtifactRegistry::Resources::RpmSigningKeys).to receive(:new)
        .with(transport: transport, reporting: reporting).and_return(rpm_signing_keys)
      allow(ArtifactRegistry::Resources::DebianSigningKeys).to receive(:new)
        .with(transport: transport, reporting: reporting).and_return(debian_signing_keys)
    end

    context 'when the client is built' do
      it 'builds one reporting and one transport on it, shared by every resource', :aggregate_failures do
        client

        expect(ArtifactRegistry::Reporting).to have_received(:new).once
        expect(ArtifactRegistry::Transport).to have_received(:new).once.with(hash_including(reporting: reporting))
        expect(ArtifactRegistry::Resources::Artifacts).to have_received(:new).once
          .with(transport: transport, reporting: reporting)
        expect(ArtifactRegistry::Resources::Upstreams).to have_received(:new).once
          .with(transport: transport, reporting: reporting)
        expect(ArtifactRegistry::Resources::Namespaces).to have_received(:new).once
          .with(transport: transport, reporting: reporting)
        expect(ArtifactRegistry::Resources::RpmSigningKeys).to have_received(:new).once
          .with(transport: transport, reporting: reporting)
        expect(ArtifactRegistry::Resources::DebianSigningKeys).to have_received(:new).once
          .with(transport: transport, reporting: reporting)
      end
    end

    where(:method_name, :resource, :arguments, :parameters) do
      [
        [:bulk_delete_artifacts, :artifacts, { slug: 'my-group', repository_name: 'my-repo', format: 'maven' },
          [[:keyreq, :slug], [:keyreq, :repository_name], [:keyreq, :format]]],
        [:delete_artifact, :artifacts,
          { slug: 'my-group', repository_name: 'my-repo', format: 'maven',
            id: 'a1b2c3d4-0000-0000-0000-000000000000' },
          [[:keyreq, :slug], [:keyreq, :repository_name], [:keyreq, :format], [:keyreq, :id]]],
        [:upstream_repositories, :upstreams,
          { slug: 'my-group', repository_name: 'my-repo', format: 'maven', include_permissions: true },
          [[:keyreq, :slug], [:keyreq, :repository_name], [:keyreq, :format], [:key, :include_permissions]]],
        [:dissociate_upstream_repository, :upstreams,
          { slug: 'my-group', repository_name: 'my-repo', format: 'maven',
            association_id: 'a1b2c3d4-0000-0000-0000-000000000000' },
          [[:keyreq, :slug], [:keyreq, :repository_name], [:keyreq, :format], [:keyreq, :association_id]]],
        [:test_upstream_connection, :upstreams, { slug: 'my-group', name: 'my-repo' },
          [[:keyreq, :slug], [:keyreq, :name]]],
        [:test_namespace_upstream_connection, :upstreams,
          { slug: 'my-group', format: 'maven', url: 'https://upstream.example.test',
            credentials: { username: 'octocat', password: 's3cret' } },
          [[:keyreq, :slug], [:keyreq, :format], [:keyreq, :url], [:key, :credentials]]],
        [:namespace, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:provision_namespace, :namespaces,
          { slug: 'my-group', platform: 'gitlab', entity_type: 'organization',
            entity_id: 'b1000000-0000-0000-0000-000000000000', billing_entity_type: 'top_level_group',
            billing_entity_id: 42 },
          [[:keyreq, :slug], [:keyreq, :platform], [:keyreq, :entity_type], [:keyreq, :entity_id],
            [:keyreq, :billing_entity_type], [:keyreq, :billing_entity_id]]],
        [:disable_namespace, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:enable_namespace, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:suspend, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:unsuspend, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:limit_block, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:unlimit_block, :namespaces, { uuid: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :uuid]]],
        [:reanchor_billing_anchor, :namespaces,
          { uuid: 'a1b2c3d4-0000-0000-0000-000000000000', billing_entity_type: 'top_level_group',
            billing_entity_id: 42, actor_user_id: 7 },
          [[:keyreq, :uuid], [:keyreq, :billing_entity_type], [:keyreq, :billing_entity_id],
            [:keyreq, :actor_user_id]]],
        [:namespace_details, :namespaces, { slug: 'my-group', include_permissions: true },
          [[:keyreq, :slug], [:key, :include_permissions]]],
        [:namespace_statistics, :namespaces, { slug: 'my-group' }, [[:keyreq, :slug]]],
        [:verify_repositories, :namespaces,
          { namespace_id: 'a1b2c3d4-0000-0000-0000-000000000000',
            repository_ids: %w[b1000000-0000-0000-0000-000000000000 b2000000-0000-0000-0000-000000000000] },
          [[:keyreq, :namespace_id], [:keyreq, :repository_ids]]],
        [:rpm_signing_keys, :rpm_signing_keys, { slug: 'my-group', limit: 20, cursor: 'abc' },
          [[:keyreq, :slug], [:key, :limit], [:key, :cursor]]],
        [:rpm_signing_key, :rpm_signing_keys, { slug: 'my-group', id: 'a1b2c3d4-0000-0000-0000-000000000000' },
          [[:keyreq, :slug], [:keyreq, :id]]],
        [:create_rpm_signing_key, :rpm_signing_keys, { slug: 'my-group', name: 'release', algorithm: 'rsa4096' },
          [[:keyreq, :slug], [:keyreq, :name], [:key, :algorithm]]],
        [:set_default_rpm_signing_key, :rpm_signing_keys,
          { slug: 'my-group', id: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :slug], [:keyreq, :id]]],
        [:delete_rpm_signing_key, :rpm_signing_keys,
          { slug: 'my-group', id: 'a1b2c3d4-0000-0000-0000-000000000000' }, [[:keyreq, :slug], [:keyreq, :id]]],
        [:debian_signing_keys, :debian_signing_keys, { slug: 'my-group', limit: 20, cursor: 'abc' },
          [[:keyreq, :slug], [:key, :limit], [:key, :cursor]]],
        [:debian_signing_key, :debian_signing_keys, { slug: 'my-group', id: 'a1b2c3d4-0000-0000-0000-000000000000' },
          [[:keyreq, :slug], [:keyreq, :id]]]
      ]
    end

    with_them do
      it 'declares its keywords explicitly, so instance_double(ArtifactRegistry::Client) checks them' do
        expect(described_class.instance_method(method_name).parameters).to eq(parameters)
      end

      context 'when every keyword is passed' do
        before do
          allow(public_send(resource)).to receive(method_name).and_return(:resource_result)
        end

        it 'forwards every keyword to the resource built on the client transport and returns its result',
          :aggregate_failures do
          expect(client.public_send(method_name, **arguments)).to eq(:resource_result)
          expect(public_send(resource)).to have_received(method_name).with(**arguments).once
        end
      end
    end

    context 'when upstream_repositories omits include_permissions' do
      before do
        allow(upstreams).to receive(:upstream_repositories).and_return([])
      end

      it 'forwards include_permissions as false' do
        client.upstream_repositories(slug: 'my-group', repository_name: 'my-repo', format: 'maven')

        expect(upstreams).to have_received(:upstream_repositories)
          .with(slug: 'my-group', repository_name: 'my-repo', format: 'maven', include_permissions: false)
      end
    end

    context 'when test_namespace_upstream_connection omits credentials' do
      before do
        allow(upstreams).to receive(:test_namespace_upstream_connection).and_return(:resource_result)
      end

      it 'forwards credentials as nil' do
        client.test_namespace_upstream_connection(slug: 'my-group', format: 'maven', url: 'https://upstream.example.test')

        expect(upstreams).to have_received(:test_namespace_upstream_connection)
          .with(slug: 'my-group', format: 'maven', url: 'https://upstream.example.test', credentials: nil)
      end
    end

    context 'when namespace_details omits include_permissions' do
      before do
        allow(namespaces).to receive(:namespace_details).and_return(:resource_result)
      end

      it 'forwards include_permissions as false' do
        client.namespace_details(slug: 'my-group')

        expect(namespaces).to have_received(:namespace_details).with(slug: 'my-group', include_permissions: false)
      end
    end

    context 'when rpm_signing_keys omits limit and cursor' do
      before do
        allow(rpm_signing_keys).to receive(:rpm_signing_keys).and_return(:resource_result)
      end

      it 'forwards limit and cursor as nil' do
        client.rpm_signing_keys(slug: 'my-group')

        expect(rpm_signing_keys).to have_received(:rpm_signing_keys).with(slug: 'my-group', limit: nil, cursor: nil)
      end
    end

    context 'when debian_signing_keys omits limit and cursor' do
      before do
        allow(debian_signing_keys).to receive(:debian_signing_keys).and_return(:resource_result)
      end

      it 'forwards limit and cursor as nil' do
        client.debian_signing_keys(slug: 'my-group')

        expect(debian_signing_keys).to have_received(:debian_signing_keys)
          .with(slug: 'my-group', limit: nil, cursor: nil)
      end
    end

    context 'when create_rpm_signing_key omits algorithm' do
      before do
        allow(rpm_signing_keys).to receive(:create_rpm_signing_key).and_return(:resource_result)
      end

      it 'forwards algorithm as nil' do
        client.create_rpm_signing_key(slug: 'my-group', name: 'release')

        expect(rpm_signing_keys).to have_received(:create_rpm_signing_key)
          .with(slug: 'my-group', name: 'release', algorithm: nil)
      end
    end

    it 'exposes no block/unblock methods', :aggregate_failures do
      %i[block unblock block_namespace unblock_namespace].each do |method|
        expect(client).not_to respond_to(method)
      end
    end
  end

  # parent_key marks a nested read and names the consumer's parent-id let; list_segment is the
  # parent segment, and sub_segment follows the id.
  shared_examples 'a keyset artifact list read' do |list_segment:, parent_key: nil, sub_segment: nil|
    raise ArgumentError, 'parent_key: and sub_segment: go together' if parent_key.nil? != sub_segment.nil?

    nested = !parent_key.nil?

    it 'returns an empty page for an existing repository that holds no artifacts' do
      stub_ar_list(body: [].to_json)

      expect(perform.nodes).to eq([])
    end

    context 'with the keyset query parameters' do
      it 'forwards limit and cursor' do
        request = stub_request(:get, request_url)
          .with(query: { limit: '100', cursor: 'opaque-cursor' })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(limit: 100, cursor: 'opaque-cursor')

        expect(request).to have_been_requested
      end

      it 'omits the query parameters that were not supplied, leaving the read on the contract sort' do
        stub_ar_list(body: list_response.to_json)

        perform

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'when parsing the Link header for cursors' do
      it 'reads the next and prev cursors from the Link header', :aggregate_failures do
        next_url = "#{request_url}?limit=20&cursor=#{next_cursor}"
        prev_url = "#{request_url}?limit=20&cursor=#{prev_cursor}"
        stub_ar_list(
          body: list_response.to_json,
          headers: json_headers.merge('Link' => %(<#{next_url}>; rel="next", <#{prev_url}>; rel="prev"))
        )

        page = perform

        expect(page.next_cursor).to eq(next_cursor)
        expect(page.prev_cursor).to eq(prev_cursor)
      end

      it 'leaves both cursors nil when the response carries no Link header', :aggregate_failures do
        stub_ar_list(body: list_response.to_json)

        page = perform

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to be_nil
      end
    end

    context 'when AR returns 404' do
      it 'returns nil rather than raising' do
        stub_request(:get, request_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform).to be_nil
      end

      it 'returns nil even when the 404 body is empty' do
        stub_request(:get, request_url).to_return(status: 404, body: '')

        expect(perform).to be_nil
      end

      it 'logs the envelope, so a path that drifted from AR is still diagnosable' do
        stub_request(:get, request_url).to_return(
          status: 404,
          body: error_envelope(code: 'not_found', message: 'repository not found', request_id: 'req-404').to_json,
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
    end

    context 'when AR returns a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope request_id and status', :aggregate_failures do
          stub_request(:get, request_url).to_return(
            status: status,
            body: error_envelope(request_id: 'req-list-id').to_json,
            headers: json_headers
          )

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.request_id).to eq('req-list-id')
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when a transport failure occurs on the GET' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries the idempotent GET once and then raises UnavailableError', :aggregate_failures do
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}', body_class: 'Hash'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '["oops"]', body_class: 'Array'
    end

    context 'when handling the credential' do
      it 'acquires it for the slug and attaches it as a Bearer header, never in the request URI',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform

        expect(request).to have_been_requested
        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, request_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end

      context 'when the client addresses an organization' do
        let(:organization) { instance_double(Organizations::Organization) }
        let(:client) do
          described_class.new(
            base_url: base_url, current_user: current_user, organization: organization, token_exchange: token_exchange
          )
        end

        # The token is minted for the addressed organization (CachesClient passes
        # self), so the exchange must see it alongside the principal.
        it 'acquires the credential for that organization' do
          stub_request(:get, request_url).to_return(status: 200, body: list_response.to_json, headers: json_headers)

          perform

          expect(token_exchange).to have_received(:token_for).with(current_user, organization)
        end
      end

      it 'redacts a credential AR echoes in an error envelope, in both the raised and the logged error',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        echoed = "rejected: Authorization: Bearer #{jwt_credential}"
        stub_request(:get, request_url)
          .to_return(status: 503, body: error_envelope(message: echoed).to_json, headers: json_headers)

        expect { perform }.to raise_error(described_class::UnavailableError) do |error|
          expect(error.message).to include('Bearer [REDACTED]')
          expect(error.message).not_to include(jwt_credential[0, 40])
        end
        expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
          expect(logged.message).not_to include(jwt_credential[0, 40])
        end
      end
    end

    context 'when slug or the repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        ''         | 'my-repo'
        '.'        | 'my-repo'
        '..'       | 'my-repo'
        'my-group' | nil
        'my-group' | ''
        'my-group' | '.'
        'my-group' | '..'
      end

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end

    separator_subjects = nested ? "slug, repository name, and #{parent_key}" : 'slug and repository name'

    context "when the #{separator_subjects} contain path separators" do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }

      let(parent_key) { 'a/b' } if nested

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        tail = ->(parent) { nested ? "#{list_segment}/#{parent}/#{sub_segment}" : list_segment }
        encoded = stub_request(:get,
          "#{base_url}/api/v1/grp%2Fx/repositories/evil%2Fsegment/#{format}/#{tail.call('a%2Fb')}")
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)
        traversed = stub_request(:get,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/#{tail.call('a/b')}")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    if nested
      context "when the #{parent_key} is blank or a bare dot-segment" do
        where(parent_key) { [nil, '', '.', '..'] }

        with_them do
          it_behaves_like 'rejecting an invalid argument before any request'
        end
      end

      it "logs the failing #{parent_key} on a 404, so per-parent drift stays diagnosable" do
        stub_request(:get, request_url).to_return(
          status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers
        )

        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(described_class::ApiError), hash_including(slug: slug, id: public_send(parent_key)))

        expect(perform).to be_nil
      end
    end
  end

  describe '#repository' do
    subject(:result) { client.repository(slug: slug, name: name) }

    let(:perform) { result }
    let(:http_method) { :get }
    let(:request_url) { repository_url }

    context 'when AR returns 200 with a repository body' do
      it 'issues a GET to the repository detail path and returns a Repository', :aggregate_failures do
        request = stub_ar_get(status: 200, body: repository_response.to_json)

        expect(result).to be_a(ArtifactRegistry::Repository)
        expect(result.name).to eq(name)
        expect(request).to have_been_requested
      end

      it 'attaches the credential, User-Agent, and correlation id to the request', :aggregate_failures do
        correlation_id = 'correlation-abc-123'
        request = stub_request(:get, repository_url)
          .with(headers: {
            'Authorization' => "Bearer #{token}",
            'User-Agent' => "GitLab/#{Gitlab::VERSION}",
            'X-Request-Id' => correlation_id
          })
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        Labkit::Correlation::CorrelationId.use_id(correlation_id) do
          expect(result).to be_a(ArtifactRegistry::Repository)
        end

        expect(request).to have_been_requested
      end

      it 'omits the correlation id header when there is no current correlation id' do
        allow(Labkit::Correlation::CorrelationId).to receive(:current_id).and_return(nil)
        stub_ar_get(status: 200, body: repository_response.to_json)

        result

        expect(a_request(:get, repository_url).with { |req| !req.headers.key?('X-Request-Id') })
          .to have_been_made
      end

      it 'acquires the credential through the token exchange with the current user and slug' do
        stub_ar_get(status: 200, body: repository_response.to_json)

        result

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
      end

      it 'sends no include_permissions and exposes nil permissions by default, whatever the body carries',
        :aggregate_failures do
        stub_ar_get(status: 200, body: repository_response.merge('permissions' => repository_permissions).to_json)

        expect(result.permissions).to be_nil
        expect(a_request(:get, repository_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'with include_permissions: true' do
      subject(:result) { client.repository(slug: slug, name: name, include_permissions: true) }

      def stub_ar_get_with_permissions(body)
        stub_request(:get, repository_url)
          .with(query: { include_permissions: 'true' })
          .to_return(status: 200, body: body.to_json, headers: json_headers)
      end

      it 'sends include_permissions=true and exposes the repository verdicts, stamped with the read and slug',
        :aggregate_failures do
        request = stub_ar_get_with_permissions(repository_response.merge('permissions' => repository_permissions))

        permissions = result.permissions

        expect(request).to have_been_requested
        expect(permissions).to be_a(ArtifactRegistry::Permissions::Verdicts)
        expect(permissions).to be_complete
        expect(permissions.allowed?('update_repository')).to be(true)
        expect(permissions.allowed?('delete_repository')).to be(false)
        expect(permissions.read).to eq(:repository)
        expect(permissions.slug).to eq(slug)
      end

      it 'drops an action the repository set does not name and reports a missing one as incomplete',
        :aggregate_failures do
        served = repository_permissions.except('delete_artifact').merge('publish_repository' => true)
        stub_ar_get_with_permissions(repository_response.merge('permissions' => served))

        permissions = result.permissions

        expect(permissions).not_to be_complete
        expect(permissions.missing_actions).to eq(%w[delete_artifact])
        expect(permissions.allowed?('publish_repository')).to be(false)
      end

      it 'exposes an absent verdict carrying the read and slug when the body has no permissions object',
        :aggregate_failures do
        stub_ar_get_with_permissions(repository_response)

        permissions = result.permissions

        expect(permissions).to be_absent
        expect(permissions.read).to eq(:repository)
        expect(permissions.slug).to eq(slug)
        expect(result.name).to eq(name)
      end

      it 'treats a permissions value that is not an object as absent' do
        stub_ar_get_with_permissions(repository_response.merge('permissions' => [true]))

        expect(result.permissions).to be_absent
      end
    end

    context 'when AR returns 404' do
      it 'returns nil' do
        stub_ar_get(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(result).to be_nil
      end

      it 'returns nil even when the 404 body is empty' do
        stub_ar_get(status: 404, body: '')

        expect(result).to be_nil
      end

      it 'returns nil even when the 404 body is malformed' do
        stub_ar_get(status: 404, body: 'bleh')

        expect(result).to be_nil
      end
    end

    context 'when AR returns 204 on a body-expecting call' do
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when no base_url is supplied' do
      let(:client) { described_class.new(current_user: current_user, token_exchange: token_exchange) }
      let(:configured_url) { 'https://ar-from-config.example.test' }

      before do
        stub_config(artifact_registry: { api_url: configured_url })
      end

      it 'issues the request against the configured api_url' do
        request = stub_request(:get, "#{configured_url}/api/v1/#{slug}/repositories/#{name}")
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        result

        expect(request).to have_been_requested
      end
    end

    context 'when base_url is blank and no api_url is configured' do
      before do
        stub_config(artifact_registry: { api_url: nil })
      end

      it 'raises ConfigurationError at construction' do
        expect do
          described_class.new(current_user: current_user, token_exchange: token_exchange)
        end.to raise_error(described_class::ConfigurationError, /base_url is required/)
      end
    end

    context 'when base_url has no http(s) scheme' do
      it 'raises ConfigurationError at construction so a config typo cannot escape the typed errors',
        :aggregate_failures do
        ['localhost:8080', 'artifact-registry.example.test', 'ftp://artifact-registry.example.test'].each do |value|
          expect do
            described_class.new(base_url: value, current_user: current_user, token_exchange: token_exchange)
          end.to raise_error(described_class::ConfigurationError, /base_url must be an http\(s\) URL/)
        end
      end
    end

    describe 'ConfigurationError' do
      it 'is a client Error outside the ArgumentError hierarchy', :aggregate_failures do
        expect(described_class::ConfigurationError.ancestors).to include(described_class::Error)
        expect(described_class::ConfigurationError.ancestors).not_to include(ArgumentError)
      end
    end

    context 'when the functional default mints no credential (a non-User principal)' do
      let(:client) { described_class.new(base_url: base_url, current_user: current_user) }

      it 'raises AuthorizationError without issuing a request', :aggregate_failures do
        request = stub_ar_get(status: 200, body: repository_response.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError, /no Artifact Registry credential/i)
        expect(request).not_to have_been_requested
      end
    end

    context 'when the token exchange is explicitly nil' do
      let(:client) { described_class.new(base_url: base_url, current_user: current_user, token_exchange: nil) }

      it 'falls back to the fail-closed default instead of crashing on the nil call', :aggregate_failures do
        request = stub_ar_get(status: 200, body: repository_response.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError, /no Artifact Registry credential/i)
        expect(request).not_to have_been_requested
      end
    end

    context 'when slug or name is blank' do
      where(:slug, :name) do
        ''         | 'my-repo'
        nil        | 'my-repo'
        'my-group' | ''
        'my-group' | nil
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_ar_get(status: 200, body: repository_response.to_json)

          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the slug and name contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/grp%2Fx/repositories/evil%2Fsegment")
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/repositories/evil/segment")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when a segment contains dot-segment traversal sequences' do
      let(:slug) { 'my-group' }
      let(:name) { '../../secret' }

      it 'escapes the separators so the value stays a single path segment', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/my-group/repositories/..%2F..%2Fsecret")
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/secret")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when a whole path segment is a bare dot-segment (`.` or `..`)' do
      where(:slug, :name) do
        '..'       | 'my-repo'
        '.'        | 'my-repo'
        'my-group' | '..'
        'my-group' | '.'
      end

      with_them do
        it 'rejects the segment without contacting the token exchange or AR', :aggregate_failures do
          request = stub_ar_get(status: 200, body: repository_response.to_json)

          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when a success response body is absent or unparseable' do
      it 'raises UnavailableError for an empty 200 body' do
        stub_ar_get(status: 200, body: '')

        expect { result }.to raise_error(described_class::UnavailableError)
      end

      it 'raises UnavailableError for an unparseable 200 body' do
        stub_request(:get, repository_url)
          .to_return(status: 200, body: 'this-is-not-json', headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError)
      end

      it 'raises UnavailableError for a non-object JSON 200 body' do
        stub_request(:get, repository_url)
          .to_return(status: 200, body: [].to_json, headers: json_headers)

        expect { result }.to raise_error(described_class::UnavailableError)
      end

      it 'raises UnavailableError for valid JSON sent with a non-JSON content-type' do
        stub_request(:get, repository_url)
          .to_return(status: 200, body: repository_response.to_json, headers: { 'Content-Type' => 'text/plain' })

        expect { result }.to raise_error(described_class::UnavailableError)
      end

      it 'logs the malformed response so it is distinguishable from a transport outage' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_get(status: 200, body: '')

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
      end
    end

    context 'when AR returns a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        502 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
        409 | ArtifactRegistry::Client::ApiError
        422 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope request_id and status', :aggregate_failures do
          stub_ar_get(status: status, body: error_envelope(request_id: 'req-mapped-id').to_json)

          expect { result }.to raise_error(error_class) do |error|
            expect(error.request_id).to eq('req-mapped-id')
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when AR rejects the credential with 401 or 403' do
      where(:status) { [401, 403] }

      with_them do
        it 'reports one redacted entry and raises AuthorizationError with its status and request_id',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          echoed = "rejected: Authorization: Bearer #{jwt_credential}"
          stub_ar_get(status: status, body: error_envelope(message: echoed, request_id: 'req-auth-id').to_json)

          expect { result }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-auth-id')
            expect(error.message).to include('Bearer [REDACTED]')
            expect(error.message).not_to include(jwt_credential[0, 40])
          end

          expect(Gitlab::ErrorTracking).to have_received(:log_exception).once
          expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
            instance_of(described_class::AuthorizationError),
            hash_including(url: base_url, method: :get, status: status, request_id: 'req-auth-id', slug: slug)
          )
          expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
            expect(logged.message).not_to include(jwt_credential[0, 40])
          end
        end
      end
    end

    context 'when a mapped error response has no usable error envelope' do
      it 'raises the mapped error with a nil request_id when the body has no error object', :aggregate_failures do
        stub_ar_get(status: 401, body: { detail: 'nope' }.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError) do |error|
          expect(error.request_id).to be_nil
        end
      end

      it 'raises the mapped error when the error body is empty', :aggregate_failures do
        stub_ar_get(status: 422, body: '')

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(422)
        end
      end

      it 'omits an error object whose keys all fall outside the snippet allowlist', :aggregate_failures do
        stub_ar_get(status: 422, body: { errors: { name: ['taken'] } }.to_json)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(422)
          expect(error.code).to be_nil
          # A nil message renders as the exception class name, so the body contributed nothing.
          expect(error.message).to eq(described_class::ApiError.name)
        end
      end

      context 'when an unrecognized JSON error object carries an allowlisted key' do
        where(:allowlisted_key) { %w[detail message title] }

        with_them do
          it 'snippets that value into the message' do
            stub_ar_get(status: 403, body: { allowlisted_key => 'the request was rejected' }.to_json)

            expect { result }.to raise_error(described_class::AuthorizationError, 'the request was rejected')
          end
        end
      end

      it 'omits a non-String value under an allowlisted key, so a nested credential cannot reach the message' do
        body = { detail: { upstream_api_key: 'sk_live_0123456789abcdef' } } # gitleaks:allow
        stub_ar_get(status: 401, body: body.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError) do |error|
          expect(error.message).to be_blank
        end
      end

      it 'redacts a credential carried in an unrecognized JSON error object', :aggregate_failures do
        stub_ar_get(status: 401, body: { detail: "rejected Bearer #{jwt_credential}" }.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError) do |error|
          expect(error.message).not_to include(jwt_credential)
          expect(error.message).to include('Bearer [REDACTED]')
        end
      end

      it 'caps an unrecognized JSON error object at the snippet limit' do
        stub_ar_get(status: 401, body: { detail: 'x' * 500 }.to_json)

        expect { result }.to raise_error(described_class::AuthorizationError) do |error|
          expect(error.message.length).to eq(ArtifactRegistry::Redaction::MAX_SNIPPET)
        end
      end

      it 'snippets a non-JSON error body into the message and caps it at the snippet limit',
        :aggregate_failures do
        html_body = "<html><body>#{'x' * 500}</body></html>"
        stub_request(:get, repository_url)
          .to_return(status: 500, body: html_body, headers: { 'Content-Type' => 'text/html' })

        expect { result }.to raise_error(described_class::UnavailableError) do |error|
          expect(error.message.length).to eq(ArtifactRegistry::Redaction::MAX_SNIPPET)
          expect(error.message).to start_with('<html>')
        end
      end

      it 'redacts an echoed Authorization header from the snippet', :aggregate_failures do
        echoed_body = "Request rejected: Authorization: Bearer #{jwt_credential} (invalid)"
        stub_request(:get, repository_url)
          .to_return(status: 400, body: echoed_body, headers: { 'Content-Type' => 'text/plain' })

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.message).not_to include(jwt_credential)
          expect(error.message).to include('Bearer [REDACTED]')
          expect(error.message).to start_with('Request rejected:')
        end
      end

      it 'redacts a bare JWT-shaped string from the snippet', :aggregate_failures do
        stub_request(:get, repository_url)
          .to_return(status: 400, body: "token #{jwt_credential} was rejected",
            headers: { 'Content-Type' => 'text/plain' })

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.message).not_to include(jwt_credential)
          expect(error.message).to eq('token [REDACTED] was rejected')
        end
      end

      it 'redacts before truncating, so a long body cannot leak a credential prefix' do
        stub_request(:get, repository_url)
          .to_return(status: 400, body: "Bearer #{jwt_credential} #{'x' * 500}",
            headers: { 'Content-Type' => 'text/plain' })

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.message).not_to include(jwt_credential[0, 40])
        end
      end
    end

    context 'when an error status carries an unreadable JSON body' do
      context 'when the unreadable body answers a 401 or 403' do
        where(:status) { [401, 403] }

        with_them do
          it 'reports the AuthorizationError exactly once and keeps the parse failure as its cause',
            :aggregate_failures do
            allow(Gitlab::ErrorTracking).to receive(:log_exception)
            stub_ar_get(status: status, body: 'not json')

            expect { result }.to raise_error(described_class::AuthorizationError) do |error|
              expect(error.cause).to be_a(Faraday::ParsingError)
            end
            expect_auth_failure_reported_once(status)
          end
        end
      end
    end

    context 'when AR returns a redirect' do
      it 'surfaces the 3xx as a typed error and never contacts the Location host', :aggregate_failures do
        redirect_target = 'https://elsewhere.example.test/steal'
        stub_request(:get, repository_url)
          .to_return(status: 302, headers: { 'Location' => redirect_target })
        target = stub_request(:get, redirect_target)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(302)
        end
        expect(target).not_to have_been_requested
      end
    end

    context 'when a transport failure occurs on the GET' do
      before do
        stub_request(:get, repository_url).to_timeout
      end

      it 'retries the idempotent GET once and then raises UnavailableError', :aggregate_failures do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, repository_url)).to have_been_made.times(retry_options[:max] + 1)
      end

      it 'logs each transport exception without leaking the credential', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)

        expect { result }.to raise_error(described_class::UnavailableError)
        # max + 1 sanitized per-attempt reports plus one terminal delivery attempt.
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).exactly(retry_options[:max] + 2).times
        expect(logged.to_s).not_to include(token)
      end
    end

    context 'when the GET fails with a TLS error' do
      before do
        stub_request(:get, repository_url).to_raise(Faraday::SSLError.new('certificate verify failed'))
      end

      it 'raises UnavailableError with a TLS-specific message and does not retry', :aggregate_failures do
        expect { result }.to raise_error(
          described_class::UnavailableError, /TLS connection failed.*certificate verify failed/
        )
        expect(a_request(:get, repository_url)).to have_been_made.once
      end
    end

    context 'when AR returns a 5xx status' do
      it 'raises UnavailableError without retrying', :aggregate_failures do
        request = stub_ar_get(status: 503, body: error_envelope(code: 'service_unavailable').to_json)

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(request).to have_been_requested.once
      end
    end
  end

  describe '#repositories' do
    let(:perform) { client.repositories(slug: slug) }
    let(:http_method) { :get }
    let(:request_url) { repositories_url }

    let(:other_repository_response) do
      repository_response.merge(
        'id' => 'b2c3d4e5-0000-0000-0000-000000000000',
        'name' => 'other-repo',
        'created_by' => '303',
        'updated_by' => '404'
      )
    end

    let(:repositories_body) do
      { 'repositories' => [repository_response, other_repository_response] }.to_json
    end

    let(:repositories_body_with_permissions) do
      {
        'permissions' => namespace_permissions,
        'repositories' => [
          repository_response.merge('permissions' => repository_permissions),
          other_repository_response.merge('permissions' => repository_permissions.merge('delete_repository' => true))
        ]
      }
    end

    context 'when AR returns a 200 with a page of repositories' do
      it 'parses the repositories into Repository value objects on the page', :aggregate_failures do
        request = stub_ar_list(body: repositories_body)
        page = client.repositories(slug: slug)

        expect(request).to have_been_requested
        expect(page.nodes).to all(be_a(ArtifactRegistry::Repository))
        expect(page.nodes.map(&:name)).to eq(%w[my-repo other-repo])
      end

      it 'returns an empty page when the repositories array is empty' do
        stub_ar_list(body: { 'repositories' => [] }.to_json)

        expect(client.repositories(slug: slug).nodes).to eq([])
      end

      it 'resolves a populated page from a single request with no per-element follow-up', :aggregate_failures do
        list = stub_ar_list(body: repositories_body)
        detail = stub_request(:get, "#{base_url}/api/v1/#{slug}/repositories/my-repo")

        client.repositories(slug: slug)

        expect(list).to have_been_requested.once
        expect(detail).not_to have_been_requested
      end

      it 'passes created_by and updated_by through as the raw opaque strings', :aggregate_failures do
        stub_ar_list(body: repositories_body)
        first = client.repositories(slug: slug).nodes.first

        expect(first.created_by).to eq('101')
        expect(first.updated_by).to eq('202')
      end

      it 'sends no include_permissions and exposes nil permissions by default, whatever the envelope carries',
        :aggregate_failures do
        stub_ar_list(body: repositories_body_with_permissions.to_json)

        page = client.repositories(slug: slug)

        expect(a_request(:get, repositories_url).with { |req| req.uri.query.blank? }).to have_been_made
        expect(page.permissions).to be_nil
        expect(page.nodes.map(&:permissions)).to all(be_nil)
      end
    end

    context 'with include_permissions: true' do
      def stub_ar_list_with_permissions(body, query: { include_permissions: 'true' })
        stub_request(:get, repositories_url)
          .with(query: query)
          .to_return(status: 200, body: body.to_json, headers: json_headers)
      end

      it 'sends include_permissions=true alongside the other query parameters' do
        request = stub_ar_list_with_permissions(repositories_body_with_permissions,
          query: { format: 'maven', limit: '50', include_permissions: 'true' })

        client.repositories(slug: slug, format: 'maven', limit: 50, include_permissions: true)

        expect(request).to have_been_requested
      end

      it 'exposes the envelope namespace verdicts on the page and each row its own repository verdicts',
        :aggregate_failures do
        stub_ar_list_with_permissions(repositories_body_with_permissions)

        page = client.repositories(slug: slug, include_permissions: true)

        expect(page.permissions).to be_a(ArtifactRegistry::Permissions::Verdicts)
        expect(page.permissions).to be_complete
        expect(page.permissions.allowed?('create_repository')).to be(true)
        expect(page.permissions.allowed?('read_artifact')).to be(false)
        expect(page.permissions.read).to eq(:repositories)
        expect(page.permissions.slug).to eq(slug)

        expect(page.nodes.map(&:name)).to eq(%w[my-repo other-repo])
        expect(page.nodes.first.visibility).to eq('private')
        expect(page.nodes.map { |row| row.permissions.allowed?('delete_repository') }).to eq([false, true])
        expect(page.nodes.map { |row| row.permissions.allowed?('create_repository') }).to all(be(false))
        expect(page.nodes.map { |row| row.permissions.read }).to all(eq(:repositories))
        expect(page.nodes.map { |row| row.permissions.slug }).to all(eq(slug))
      end

      it 'exposes absent verdicts carrying the read and slug when the envelope and its rows have none',
        :aggregate_failures do
        stub_ar_list_with_permissions({ 'repositories' => [repository_response] })

        page = client.repositories(slug: slug, include_permissions: true)

        expect(page.permissions).to be_absent
        expect(page.permissions.read).to eq(:repositories)
        expect(page.permissions.slug).to eq(slug)
        expect(page.nodes.first.permissions).to be_absent
        expect(page.nodes.first.permissions.read).to eq(:repositories)
        expect(page.nodes.first.name).to eq(name)
      end

      it 'exposes the envelope verdicts as incomplete when an action of the namespace set is missing' do
        served = namespace_permissions.except('create_repository')
        stub_ar_list_with_permissions(repositories_body_with_permissions.merge('permissions' => served))

        page = client.repositories(slug: slug, include_permissions: true)

        expect(page.permissions.missing_actions).to eq(%w[create_repository])
      end
    end

    context 'with query parameters' do
      it 'forwards format, kind, sort, order, limit, and cursor as query parameters' do
        request = stub_request(:get, repositories_url)
          .with(query: {
            format: 'maven', kind: 'hosted', sort: 'name', order: 'asc', limit: '50', cursor: 'opaque-cursor'
          })
          .to_return(status: 200, body: repositories_body, headers: json_headers)

        client.repositories(
          slug: slug, format: 'maven', kind: 'hosted', sort: 'name', order: 'asc', limit: 50, cursor: 'opaque-cursor'
        )

        expect(request).to have_been_requested
      end

      it 'omits the query parameters that were not supplied' do
        stub_ar_list(body: repositories_body)

        client.repositories(slug: slug)

        expect(a_request(:get, repositories_url).with { |req| req.uri.query.blank? }).to have_been_made
      end

      it 'sends a single-valued format and kind as one unbracketed parameter each' do
        request = stub_query_string('format=maven&kind=hosted&limit=50')

        client.repositories(slug: slug, format: 'maven', kind: 'hosted', limit: 50)

        expect(request).to have_been_requested
      end

      context 'with list-valued filters' do
        around do |example|
          notation = WebMock::Config.instance.query_values_notation
          WebMock::Config.instance.query_values_notation = :flat_array
          example.run
        ensure
          WebMock::Config.instance.query_values_notation = notation
        end

        it 'repeats format and kind once per value, rather than bracketing the key' do
          request = stub_query_string('format=docker&format=oci&kind=hosted&kind=remote&limit=50')

          client.repositories(slug: slug, format: %w[docker oci], kind: %w[hosted remote], limit: 50)

          expect(request).to have_been_requested
        end
      end

      def stub_query_string(query_string)
        stub_request(:get, "#{repositories_url}?#{query_string}")
          .to_return(status: 200, body: repositories_body, headers: json_headers)
      end

      it 'forwards a cursor verbatim on a follow-up call' do
        request = stub_request(:get, repositories_url)
          .with(query: { cursor: next_cursor })
          .to_return(status: 200, body: repositories_body, headers: json_headers)

        client.repositories(slug: slug, cursor: next_cursor)

        expect(request).to have_been_requested
      end
    end

    context 'when parsing the Link header for cursors (RFC 8288)' do
      def stub_list_with_link(link)
        stub_ar_list(body: repositories_body, headers: json_headers.merge('Link' => link))
      end

      it 'reads the next and prev cursors from the Link header', :aggregate_failures do
        next_url = "#{base_url}/api/v1/#{slug}/repositories?limit=20&cursor=#{next_cursor}"
        prev_url = "#{base_url}/api/v1/#{slug}/repositories?limit=20&cursor=#{prev_cursor}"
        stub_list_with_link(%(<#{next_url}>; rel="next", <#{prev_url}>; rel="prev"))

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to eq(next_cursor)
        expect(page.prev_cursor).to eq(prev_cursor)
      end

      it 'returns a nil prev cursor and logs nothing on the first page (Link carries only rel="next")',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_list_with_link(%(<#{base_url}/api/v1/#{slug}/repositories?cursor=#{next_cursor}>; rel="next"))

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to eq(next_cursor)
        expect(page.prev_cursor).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end

      it 'returns a nil next cursor and logs nothing on the final page (Link carries only rel="prev")',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_list_with_link(%(<#{base_url}/api/v1/#{slug}/repositories?cursor=#{prev_cursor}>; rel="prev"))

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to eq(prev_cursor)
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end

      it 'returns nil cursors and logs nothing when the response carries no Link header', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_list(body: repositories_body)

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end

      it 'returns nil cursors and logs when a link URI is malformed', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_list_with_link('<https://ar/a b?cursor=x>; rel="next"')

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(URI::InvalidURIError), hash_including(url: base_url, slug: slug)
        )
      end

      it 'keeps the prev cursor when another link URI is malformed', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        prev_url = "#{repositories_url}?limit=20&cursor=#{prev_cursor}"
        stub_list_with_link(%(<https://ar/a b?cursor=x>; rel="next", <#{prev_url}>; rel="prev"))

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to eq(prev_cursor)
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(URI::InvalidURIError), hash_including(url: base_url, slug: slug)
        )
      end

      it 'returns a nil next cursor and logs when the next link carries no cursor', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_list_with_link(%(<#{repositories_url}?limit=20>; rel="next"))

        page = client.repositories(slug: slug)

        expect(page.next_cursor).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::Error), hash_including(url: base_url, slug: slug)
        )
      end

      context 'when the parser drops every rel the client reads' do
        shared_examples 'a Link header the parser yields no usable rel from' do
          it 'returns nil cursors and logs the dropped header', :aggregate_failures do
            allow(Gitlab::ErrorTracking).to receive(:log_exception)
            stub_list_with_link(link)

            page = client.repositories(slug: slug)

            expect(page.next_cursor).to be_nil
            expect(page.prev_cursor).to be_nil
            expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
              instance_of(described_class::Error), hash_including(url: base_url, slug: slug)
            )
          end
        end

        context 'when the only rel is the "previous" synonym of "prev"' do
          let(:link) { %(<#{repositories_url}?cursor=#{prev_cursor}>; rel="previous") }

          it_behaves_like 'a Link header the parser yields no usable rel from'
        end

        context 'when the link URI contains a comma, which the parser splits on' do
          let(:link) { %(<#{repositories_url}?cursor=a,b>; rel="next") }

          it_behaves_like 'a Link header the parser yields no usable rel from'
        end

        context 'when the link URI is longer than the parser accepts' do
          let(:link) { %(<#{repositories_url}?cursor=#{'x' * 520}>; rel="next") }

          it_behaves_like 'a Link header the parser yields no usable rel from'
        end
      end
    end

    # A non-Hash body is refused on body_class alone and reports no list_class.
    # The rest share body_class: Hash, so list_class is what tells them apart
    # in Sentry.
    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body',
        status: 204, body: '', body_class: 'NilClass', expect_no_list_class: true
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{}', body_class: 'Hash', list_class: 'NilClass', label: 'no repositories key'

      # Only the envelope reads. A bare array is refused on the body's own class,
      # before anything looks inside it, so a page of well-formed repository
      # objects is refused exactly as a page of strings is.
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '[{"name":"my-repo"}]', body_class: 'Array', expect_no_list_class: true,
        label: 'bare array of repository objects'
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '["oops"]', body_class: 'Array', expect_no_list_class: true,
        label: 'bare array of strings'

      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"repositories":null}', body_class: 'Hash', list_class: 'NilClass',
        label: 'null repositories'
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"repositories":{}}', body_class: 'Hash', list_class: 'Hash',
        label: 'object repositories'
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"repositories":"oops"}', body_class: 'Hash', list_class: 'String',
        label: 'non-array repositories'
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"repositories":["oops"]}', body_class: 'Hash', list_class: 'Array',
        label: 'array of strings'

      # Every element is checked, not just the first. Relaxing the guard to
      # `list.first.is_a?(Hash)` or `list.grep(Hash)` keeps the cases above green
      # while a part-malformed page either drops rows or raises inside
      # Repository.new.
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"repositories":[{"name":"my-repo"},"oops"]}', body_class: 'Hash',
        list_class: 'Array', label: 'array mixing objects and strings'
    end

    context 'when slug is blank or a bare dot-segment' do
      where(:slug) { [nil, '', '.', '..'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_ar_list(body: repositories_body)

          expect { client.repositories(slug: slug) }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when AR returns 404 (the slug did not resolve to a namespace)' do
      before do
        stub_request(:get, repositories_url)
          .to_return(
            status: 404,
            body: error_envelope(code: 'not_found', message: 'namespace not found', request_id: 'req-404').to_json,
            headers: json_headers
          )
      end

      # AR answers 404 both for a namespace that does not exist and for one the caller may not
      # see, so the absence is reported the way #repository reports it rather than raised.
      it 'returns nil rather than raising' do
        expect(client.repositories(slug: slug)).to be_nil
      end

      it 'logs the envelope, so a slug that drifted from AR is still diagnosable' do
        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(described_class::ApiError),
            hash_including(url: base_url, slug: slug)) do |error, _context|
          expect(error.status).to eq(404)
          expect(error.code).to eq('not_found')
          expect(error.request_id).to eq('req-404')
        end

        client.repositories(slug: slug)
      end

      it 'returns nil even when the 404 body is empty' do
        stub_request(:get, repositories_url).to_return(status: 404, body: '')

        expect(client.repositories(slug: slug)).to be_nil
      end
    end

    context 'when AR answers 403 with a namespace state reason code' do
      it 'raises NamespaceStateError carrying the code and files no error report', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, repositories_url).to_return(
          status: 403,
          body: error_envelope(code: 'namespace_disabled', message: 'disabled', request_id: 'req-403').to_json,
          headers: json_headers
        )

        expect { client.repositories(slug: slug) }
          .to raise_error(described_class::NamespaceStateError, 'disabled') do |error|
            expect(error).to have_attributes(status: 403, code: 'namespace_disabled', request_id: 'req-403')
          end
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when the slug contains path separators' do
      let(:slug) { 'grp/x' }

      it 'percent-encodes the slug segment so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/grp%2Fx/repositories")
          .to_return(status: 200, body: repositories_body, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/repositories")

        client.repositories(slug: slug)

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#repository_statistics' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:request_url) { "#{repository_url}/statistics" }

    let(:stored_counters) { { 'artifacts_count' => 3, 'size_bytes' => 987_654, 'downloads_count' => 11 } }
    let(:maven_statistics) do
      stored_counters.merge('packages_count' => 1, 'versions_count' => 2, 'files_count' => 6)
    end

    let(:npm_statistics) do
      stored_counters.merge('packages_count' => 4, 'versions_count' => 8, 'files_count' => 10,
        'dist_tags_count' => 12)
    end

    let(:container_statistics) do
      stored_counters.merge('images_count' => 5, 'tags_count' => 7, 'manifests_count' => 9)
    end

    let(:statistics_response) { maven_statistics }

    def perform
      client.repository_statistics(slug: slug, repository_name: name, format: format)
    end

    it 'reads the repository statistics path with no query and no format segment', :aggregate_failures do
      request = stub_request(:get, request_url)
        .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)

      perform

      expect(request).to have_been_requested.once
      expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      expect(a_request(:get, %r{/#{format}/})).not_to have_been_made
    end

    context 'with each format branch of the response' do
      where(:format, :branch, :reader, :count, :other_reader) do
        'maven'  | :maven_statistics     | :packages_count | 1 | :images_count
        'npm'    | :npm_statistics       | :packages_count | 4 | :images_count
        'docker' | :container_statistics | :images_count   | 5 | :packages_count
        'oci'    | :container_statistics | :images_count   | 5 | :packages_count
      end

      with_them do
        it 'returns a RepositoryStatistics with the family count and nil for the other', :aggregate_failures do
          stub_request(:get, request_url)
            .to_return(status: 200, body: public_send(branch).to_json, headers: json_headers)

          result = perform

          expect(result).to be_a(ArtifactRegistry::RepositoryStatistics)
          expect(result.public_send(reader)).to eq(count)
          expect(result.public_send(other_reader)).to be_nil
        end
      end
    end

    context 'when the hosted repository holds nothing' do
      where(:format, :branch, :reader) do
        'maven'  | :maven_statistics     | :packages_count
        'docker' | :container_statistics | :images_count
      end

      with_them do
        it 'reads the zero count as a count rather than an absence' do
          body = public_send(branch).merge(reader.to_s => 0)
          stub_request(:get, request_url).to_return(status: 200, body: body.to_json, headers: json_headers)

          expect(perform.public_send(reader)).to eq(0)
        end
      end
    end

    context 'when AR answers 404' do
      where(:body) do
        [
          '{"error":{"code":"not_found"}}',
          '',
          'not json'
        ]
      end

      with_them do
        it 'returns nil and reports nothing to error tracking', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(status: 404, body: body, headers: json_headers)

          expect(perform).to be_nil
          expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
        end
      end
    end

    context 'when AR answers 401, 403, or a 4xx other than 404' do
      where(:status, :error_class, :log_count) do
        401 | ArtifactRegistry::Client::AuthorizationError | 1
        403 | ArtifactRegistry::Client::AuthorizationError | 1
        400 | ArtifactRegistry::Client::ApiError           | 0
        409 | ArtifactRegistry::Client::ApiError           | 0
        422 | ArtifactRegistry::Client::ApiError           | 0
      end

      with_them do
        it 'raises the mapped exception preserving request_id and status, reporting only a 401 or 403',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(
            status: status, body: error_envelope(request_id: 'req-stats-id').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-stats-id')
          end
          expect(Gitlab::ErrorTracking).to have_received(:log_exception).exactly(log_count).times
          expect(Gitlab::ErrorTracking).to have_received(:log_exception)
            .with(instance_of(error_class), hash_including(status: status, request_id: 'req-stats-id'))
            .exactly(log_count).times
        end
      end
    end

    context 'when AR answers 429 or a 5xx' do
      where(:status) { [429, 500, 501, 502, 503] }

      with_them do
        it 'raises UnavailableError preserving request_id and status, with one error-tracking delivery carrying both',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(
            status: status, body: error_envelope(request_id: 'req-stats-id').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(described_class::UnavailableError) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-stats-id')
          end
          expect(Gitlab::ErrorTracking).to have_received(:log_exception).once.with(
            instance_of(described_class::UnavailableError),
            hash_including(status: status, request_id: 'req-stats-id')
          )
        end
      end
    end

    context 'when AR answers a 500 whose body fails JSON parsing' do
      it 'raises UnavailableError keeping the status, with one error-tracking delivery carrying it',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url).to_return(status: 500, body: 'not json', headers: json_headers)

        expect { perform }.to raise_error(described_class::UnavailableError, /unreadable response/) do |error|
          expect(error.status).to eq(500)
        end
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).once.with(
          instance_of(described_class::UnavailableError), hash_including(status: 500)
        )
      end
    end

    context 'when a timeout or connection failure occurs on the GET' do
      where(:failure, :fail_request) do
        'a timeout'            | ->(stub) { stub.to_timeout }
        'a connection failure' | ->(stub) { stub.to_raise(Faraday::ConnectionFailed) }
      end

      with_them do
        it 'retries once, raises UnavailableError, and logs each attempt plus the terminal failure',
          :aggregate_failures do
          logged = []
          allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
          stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
          fail_request.call(stub_request(:get, request_url))

          expect { perform }.to raise_error(described_class::UnavailableError)
          expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
          expect(Gitlab::ErrorTracking).to have_received(:log_exception).exactly(retry_options[:max] + 2).times
          expect(logged.to_s).not_to include(token)
        end
      end
    end

    context 'when the GET fails with a TLS error' do
      it 'raises UnavailableError without retrying, logging the one attempt plus the terminal failure',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url).to_raise(Faraday::SSLError.new('certificate verify failed'))

        expect { perform }.to raise_error(
          described_class::UnavailableError, /TLS connection failed.*certificate verify failed/
        )
        expect(a_request(:get, request_url)).to have_been_made.once
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).twice
      end
    end

    context 'when handling the credential' do
      let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'svc') }

      let(:client) do
        described_class.new(base_url: base_url, current_user: current_user,
          token_exchange: token_exchange, service_credential: service_credential)
      end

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

    context 'when AR answers 200 without the count the format family requires' do
      context 'with a maven read' do
        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}',
          body_class: 'Hash', label: 'maven, no count'
        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"images_count":5}',
          body_class: 'Hash', label: 'maven, only images_count'
      end

      context 'with an npm read' do
        let(:format) { 'npm' }

        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"images_count":5}',
          body_class: 'Hash', label: 'npm, only images_count'
      end

      context 'with a docker read' do
        let(:format) { 'docker' }

        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}',
          body_class: 'Hash', label: 'docker, no count'
        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"packages_count":1}',
          body_class: 'Hash', label: 'docker, only packages_count'
      end

      context 'with an oci read' do
        let(:format) { 'oci' }

        it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"packages_count":1}',
          body_class: 'Hash', label: 'oci, only packages_count'
      end
    end

    context 'when AR answers 200 with the family count present but null' do
      where(:format, :body, :reader) do
        'maven'  | '{"packages_count":null}' | :packages_count
        'npm'    | '{"packages_count":null}' | :packages_count
        'docker' | '{"images_count":null}'   | :images_count
        'oci'    | '{"images_count":null}'   | :images_count
      end

      with_them do
        it 'returns the value object with a null count rather than refusing the body', :aggregate_failures do
          stub_request(:get, request_url).to_return(status: 200, body: body, headers: json_headers)

          result = perform

          expect(result).to be_a(ArtifactRegistry::RepositoryStatistics)
          expect(result.public_send(reader)).to be_nil
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '["oops"]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when slug or the repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        ''         | 'my-repo'
        '.'        | 'my-repo'
        '..'       | 'my-repo'
        'my-group' | nil
        'my-group' | ''
        'my-group' | '.'
        'my-group' | '..'
      end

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

    context 'when the format is not one Artifact Registry serves' do
      where(:format) { [nil, '', 'helm', 'not-a-format'] }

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

    context 'when the slug and repository name contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{base_url}/api/v1/grp%2Fx/repositories/evil%2Fsegment/statistics")
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/repositories/evil/segment/statistics")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#packages' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:request_url) { "#{repository_url}/#{format}/packages" }
    let(:perform) { perform_with }

    let(:maven_package_response) do
      {
        'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
        'group_id' => 'com.example.tools',
        'artifact_id' => 'payment-core',
        'last_downloaded_at' => '2026-07-03T09:15:00Z'
      }
    end

    let(:other_maven_package_response) do
      maven_package_response.merge('id' => 'b2c3d4e5-0000-0000-0000-000000000000', 'artifact_id' => 'payment-api')
    end

    let(:list_response) { [maven_package_response, other_maven_package_response] }

    def perform_with(**arguments)
      client.packages(slug: slug, repository_name: name, format: format, **arguments)
    end

    it_behaves_like 'a keyset artifact list read', list_segment: 'packages'

    context 'when the repository format is maven' do
      it 'reads under the maven segment and returns MavenPackage rows on a Page', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::MavenPackage))
        expect(page.nodes.map(&:id)).to eq(
          %w[a1b2c3d4-0000-0000-0000-000000000000 b2c3d4e5-0000-0000-0000-000000000000]
        )
        expect(page.nodes.map(&:group_id)).to eq(%w[com.example.tools com.example.tools])
        expect(page.nodes.map(&:artifact_id)).to eq(%w[payment-core payment-api])
      end
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      let(:npm_package_response) do
        {
          'id' => 'c3d4e5f6-0000-0000-0000-000000000000',
          'name' => '@acme/ui-components',
          'scope' => '@acme',
          'versions_count' => 7,
          'tags_count' => 2,
          'last_downloaded_at' => '2026-07-03T09:15:00Z'
        }
      end

      let(:unscoped_npm_package_response) do
        npm_package_response.merge(
          'id' => 'd4e5f6a7-0000-0000-0000-000000000000',
          'name' => 'ui-components',
          'scope' => nil,
          'versions_count' => 1
        )
      end

      let(:list_response) { [npm_package_response, unscoped_npm_package_response] }

      it 'reads under the npm segment and returns NpmPackage rows carrying name, scope, and the count',
        :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::NpmPackage))
        expect(page.nodes.map(&:id)).to eq(
          %w[c3d4e5f6-0000-0000-0000-000000000000 d4e5f6a7-0000-0000-0000-000000000000]
        )
        expect(page.nodes.map(&:name)).to eq(['@acme/ui-components', 'ui-components'])
        expect(page.nodes.map(&:scope)).to eq(['@acme', nil])
        expect(page.nodes.map(&:versions_count)).to eq([7, 1])
      end
    end

    context 'when the repository format is debian' do
      let(:format) { 'debian' }

      let(:list_response) do
        [{ 'id' => 'c3d4e5f6-0000-0000-0000-000000000000', 'name' => 'hello', 'versions_count' => 3,
           'last_downloaded_at' => nil }]
      end

      it 'reads under the debian segment and returns DebianPackage rows', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page.nodes).to all(be_a(ArtifactRegistry::DebianPackage))
        expect(page.nodes.map(&:name)).to eq(%w[hello])
      end
    end

    context 'when the repository format is rpm' do
      let(:format) { 'rpm' }

      let(:list_response) do
        [{ 'id' => 'e5f6a7b8-0000-0000-0000-000000000000', 'name' => 'hello', 'versions_count' => 3,
           'last_downloaded_at' => nil }]
      end

      it 'reads under the rpm segment and returns RpmPackage rows carrying the name', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page.nodes).to all(be_a(ArtifactRegistry::RpmPackage))
        expect(page.nodes.map(&:name)).to eq(%w[hello])
      end
    end

    context 'with the search query parameter' do
      let(:format) { 'rpm' }

      it 'forwards search alongside the keyset parameters' do
        request = stub_request(:get, request_url)
          .with(query: { search: 'hello', limit: '20' })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(search: 'hello', limit: 20)

        expect(request).to have_been_requested
      end

      where(:format) { %w[maven npm] }

      with_them do
        it 'refuses search on a format whose packages list answers 400 to it, without contacting AR',
          :aggregate_failures do
          request = stub_ar_list(body: list_response.to_json)

          expect { perform_with(search: 'hello') }
            .to raise_error(ArgumentError, 'search is only accepted for rpm packages')
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end

      it 'omits search when the caller supplies none' do
        stub_ar_list(body: list_response.to_json)

        perform

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'when the format is not one the packages endpoint serves' do
      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#images' do
    let(:format) { 'docker' }
    let(:http_method) { :get }
    let(:request_url) { "#{repository_url}/#{format}/images" }
    let(:perform) { perform_with }

    let(:image_response) do
      {
        'id' => 'a1b2c3d4-0000-0000-0000-000000000000',
        'name' => 'api-gateway',
        'last_downloaded_at' => '2026-07-03T09:15:00Z'
      }
    end

    let(:other_image_response) do
      image_response.merge('id' => 'b2c3d4e5-0000-0000-0000-000000000000', 'name' => 'billing-worker')
    end

    let(:list_response) { [image_response, other_image_response] }

    def perform_with(**arguments)
      client.images(slug: slug, repository_name: name, format: format, **arguments)
    end

    it_behaves_like 'a keyset artifact list read', list_segment: 'images'

    context 'when the repository is a container repository' do
      where(:format) { %w[docker oci] }

      with_them do
        it 'reads under the repository format segment and returns Image rows on a Page',
          :aggregate_failures do
          request = stub_ar_list(body: list_response.to_json)

          page = perform

          expect(request).to have_been_requested
          expect(page).to be_a(ArtifactRegistry::Page)
          expect(page.nodes).to all(be_a(ArtifactRegistry::Image))
          expect(page.nodes.map(&:id)).to eq(
            %w[a1b2c3d4-0000-0000-0000-000000000000 b2c3d4e5-0000-0000-0000-000000000000]
          )
          expect(page.nodes.map(&:name)).to eq(%w[api-gateway billing-worker])
        end
      end
    end

    context 'when the format is not one the images endpoint serves' do
      where(:format) { [nil, '', 'maven', 'npm', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  shared_examples 'a single-artifact read' do |collection:|
    context 'when AR returns 404' do
      it 'returns nil rather than raising, and reports nothing to error tracking', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform).to be_nil
        # Deliberately silent, unlike the list reads, so a crawled bad URL is not a Sentry event.
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end

      it 'returns nil even when the 404 body is empty' do
        stub_request(:get, request_url).to_return(status: 404, body: '')

        expect(perform).to be_nil
      end

      it 'returns nil even when a 404 body is unparseable but labelled JSON, as an intermediary sends' do
        stub_request(:get, request_url).to_return(status: 404, body: 'not json', headers: json_headers)

        expect(perform).to be_nil
      end
    end

    context 'with no keyset query parameters' do
      it 'issues the read on the artifact detail path with no query string' do
        stub_request(:get, request_url).to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        perform

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'when AR returns a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope request_id and status', :aggregate_failures do
          stub_request(:get, request_url).to_return(
            status: status,
            body: error_envelope(request_id: 'req-detail-id').to_json,
            headers: json_headers
          )

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.request_id).to eq('req-detail-id')
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when a transport failure occurs on the GET' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries the idempotent GET once and then raises UnavailableError', :aggregate_failures do
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      # A 200 {} passes the Hash check but has no id, so it must fail loud rather than resolve present.
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}', body_class: 'Hash'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '["oops"]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when handling the credential' do
      it 'acquires it for the slug and attaches it as a Bearer header, never in the request URI',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        perform

        expect(request).to have_been_requested
        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, request_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end

      it 'redacts a credential AR echoes in an error envelope, in both the raised and the logged error',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        echoed = "rejected: Authorization: Bearer #{jwt_credential}"
        stub_request(:get, request_url)
          .to_return(status: 503, body: error_envelope(message: echoed).to_json, headers: json_headers)

        expect { perform }.to raise_error(described_class::UnavailableError) do |error|
          expect(error.message).to include('Bearer [REDACTED]')
          expect(error.message).not_to include(jwt_credential)
        end
        expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
          expect(logged.message).not_to include(jwt_credential)
        end
      end
    end

    context 'when slug or the repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        ''         | 'my-repo'
        '.'        | 'my-repo'
        '..'       | 'my-repo'
        'my-group' | nil
        'my-group' | ''
        'my-group' | '.'
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(repository_url)}}).to_return(
            status: 200, body: artifact_response.to_json, headers: json_headers
          )

          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    # A malformed id resolves to the same not-found outcome as a real 404 rather than raising the
    # way a blank slug or repository name does, so a bad deep link exposes no id-syntax oracle.
    # A non-String id whose to_s is a dot segment is caught too, so it cannot reach the wire.
    context 'when the id is blank, a bare dot-segment, or over the byte cap' do
      where(:artifact_id) do
        [
          nil, '', '.', '..', :'.', :'..',
          'a' * (described_class::MAX_DEEP_LINK_BYTES + 1),
          'é' * described_class::MAX_DEEP_LINK_BYTES # within the cap in characters, over it in bytes
        ]
      end

      with_them do
        it 'resolves nil without contacting AR, indistinguishable from a real 404', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(repository_url)}}).to_return(
            status: 200, body: artifact_response.to_json, headers: json_headers
          )

          expect(perform).to be_nil
          expect(request).not_to have_been_requested
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when the id is exactly the deep-link byte cap' do
      let(:artifact_id) { 'a' * described_class::MAX_DEEP_LINK_BYTES }

      it 'reads it, so the cap is an upper bound and not off by one', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        expect(perform).not_to be_nil
        expect(request).to have_been_requested
      end
    end

    # Pins today's id-only contract; https://gitlab.com/gitlab-org/gitlab/-/work_items/633964 widens it.
    context 'when a 200 body carries an id but omits the other fields' do
      it 'builds the row, since a single-artifact read requires only the id' do
        stub_request(:get, request_url)
          .to_return(status: 200, body: { 'id' => artifact_id }.to_json, headers: json_headers)

        expect(perform.id).to eq(artifact_id)
      end
    end

    context 'when a 200 body carries a null id' do
      it_behaves_like 'rejecting an unexpected success body',
        status: 200, body: '{"id":null}', body_class: 'Hash', label: 'a present but null id'
    end

    context 'when the slug, repository name, and id contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:artifact_id) { 'a/b' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/#{collection}/a%2Fb"
        encoded = stub_request(:get, "#{base_url}/api/v1/#{encoded_path}")
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/#{collection}/a/b")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#package' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:artifact_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/packages/#{artifact_id}" }

    let(:artifact_response) do
      {
        'id' => artifact_id,
        'group_id' => 'com.example.tools',
        'artifact_id' => 'payment-core'
      }
    end

    def perform
      client.package(slug: slug, repository_name: name, format: format, id: artifact_id)
    end

    it_behaves_like 'a single-artifact read', collection: 'packages'

    context 'when the repository format is maven' do
      it 'reads under the maven packages segment and returns a MavenPackage', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::MavenPackage)
        expect(result.id).to eq(artifact_id)
        expect(result.group_id).to eq('com.example.tools')
        expect(result.artifact_id).to eq('payment-core')
      end
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      let(:artifact_response) do
        {
          'id' => artifact_id,
          'name' => '@acme/ui-components',
          'scope' => '@acme',
          'versions_count' => 7
        }
      end

      it 'reads under the npm packages segment and returns an NpmPackage', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::NpmPackage)
        expect(result.id).to eq(artifact_id)
        expect(result.name).to eq('@acme/ui-components')
        expect(result.scope).to eq('@acme')
        expect(result.versions_count).to eq(7)
      end
    end

    context 'when the repository format is debian' do
      let(:format) { 'debian' }
      let(:artifact_response) { { 'id' => artifact_id, 'name' => 'hello', 'versions_count' => 3 } }

      it 'reads under the debian packages segment and returns a DebianPackage', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::DebianPackage)
        expect(result.name).to eq('hello')
      end
    end

    context 'when the format is not one the packages endpoint serves' do
      let(:list_response) { [artifact_response] }

      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#image' do
    let(:format) { 'docker' }
    let(:http_method) { :get }
    let(:artifact_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/images/#{artifact_id}" }

    let(:artifact_response) do
      {
        'id' => artifact_id,
        'name' => 'api-gateway'
      }
    end

    def perform
      client.image(slug: slug, repository_name: name, format: format, id: artifact_id)
    end

    it_behaves_like 'a single-artifact read', collection: 'images'

    context 'when the repository is a container repository' do
      where(:format) { %w[docker oci] }

      with_them do
        it 'reads under the repository format images segment and returns an Image', :aggregate_failures do
          request = stub_request(:get, request_url)
            .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

          result = perform

          expect(request).to have_been_requested
          expect(result).to be_a(ArtifactRegistry::Image)
          expect(result.id).to eq(artifact_id)
          expect(result.name).to eq('api-gateway')
        end
      end
    end

    context 'when the format is not one the images endpoint serves' do
      let(:list_response) { [artifact_response] }

      where(:format) { [nil, '', 'maven', 'npm', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#versions' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:package_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/packages/#{package_id}/versions" }
    let(:perform) { perform_with }

    let(:version_response) do
      {
        'id' => 'v1000-0000-0000-0000-000000000000',
        'version' => '1.10.0',
        'created_at' => '2026-07-03T09:15:00Z',
        'created_by' => '101',
        'project_id' => '202',
        'git_commit_sha' => 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef'
      }
    end

    let(:other_version_response) do
      version_response.merge('id' => 'v0900-0000-0000-0000-000000000000', 'version' => '1.9.0')
    end

    let(:list_response) { [version_response, other_version_response] }

    def perform_with(**arguments)
      client.versions(slug: slug, repository_name: name, format: format, package_id: package_id, **arguments)
    end

    it_behaves_like 'a keyset artifact list read', list_segment: 'packages',
      parent_key: :package_id, sub_segment: 'versions'

    context 'when the repository format is maven' do
      it 'reads the versions sub-collection and returns Version rows on a Page', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::Version))
        expect(page.nodes.map(&:version)).to eq(%w[1.10.0 1.9.0])
      end

      it 'passes the three attribution references through unresolved, as raw opaque strings',
        :aggregate_failures do
        stub_ar_list(body: [version_response].to_json)

        version = perform.nodes.first

        expect(version.created_by).to eq('101')
        expect(version.project_id).to eq('202')
        expect(version.git_commit_sha).to eq('deadbeefdeadbeefdeadbeefdeadbeefdeadbeef')
      end

      # A continuation read whose package was deleted between pages 404s and resolves nil, the same
      # not-found outcome as a first-page read. The connection consumer (Step 6) guards the nil.
      it 'resolves nil when a cursor-supplied continuation read 404s' do
        stub_request(:get, request_url)
          .with(query: hash_including(cursor: 'next-cursor'))
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform_with(cursor: 'next-cursor')).to be_nil
      end
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      it 'reads under the npm packages segment' do
        request = stub_ar_list(body: list_response.to_json)

        perform

        expect(request).to have_been_requested
      end
    end

    context 'when the repository format is rpm' do
      let(:format) { 'rpm' }

      let(:list_response) do
        [version_response.merge(
          'epoch' => 0, 'version' => '1.2', 'release' => '3.el9', 'architecture' => 'x86_64',
          'file_name' => 'hello-1.2-3.el9.x86_64.rpm', 'summary' => 'Prints a greeting',
          'size' => 48_213, 'sha256' => 'ab12' * 16
        )]
      end

      it 'reads under the rpm packages segment and returns the one package file on each version',
        :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        version = perform.nodes.first

        expect(request).to have_been_requested
        expect(version).to have_attributes(
          epoch: 0, version: '1.2', release: '3.el9', architecture: 'x86_64',
          file_name: 'hello-1.2-3.el9.x86_64.rpm', summary: 'Prints a greeting', size: 48_213, sha256: 'ab12' * 16
        )
      end
    end

    context 'with the architecture query parameter' do
      let(:format) { 'rpm' }

      it 'forwards architecture alongside the keyset parameters' do
        request = stub_request(:get, request_url)
          .with(query: { architecture: 'x86_64', limit: '20' })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(architecture: 'x86_64', limit: 20)

        expect(request).to have_been_requested
      end

      where(:format) { %w[maven npm] }

      with_them do
        it 'refuses architecture on a format whose versions list answers 400 to it, without contacting AR',
          :aggregate_failures do
          request = stub_ar_list(body: list_response.to_json)

          expect { perform_with(architecture: 'x86_64') }
            .to raise_error(ArgumentError, 'architecture is only accepted for rpm versions')
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'with the sort and order query parameters' do
      it 'forwards sort and order alongside the keyset parameters' do
        request = stub_request(:get, request_url)
          .with(query: { sort: 'version', order: 'asc', limit: '100', cursor: 'opaque-cursor' })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(sort: 'version', order: 'asc', limit: 100, cursor: 'opaque-cursor')

        expect(request).to have_been_requested
      end

      it 'omits sort and order when the caller supplies neither, leaving the read on the contract sort' do
        stub_ar_list(body: list_response.to_json)

        perform

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'with the list filters' do
      where(:filter, :value, :sent) do
        :created_after  | Time.utc(2026, 10, 28, 9, 15, 30.25r)      | '2026-10-28T09:15:30.250000Z'
        :created_before | Time.new(2026, 11, 27, 12, 0, 0, '+02:00') | '2026-11-27T10:00:00.000000Z'
        :search         | 'Core 1.'                                  | 'Core 1.'
      end

      with_them do
        it 'sends the filter alone, a time as a UTC RFC 3339 instant' do
          request = stub_request(:get, request_url)
            .with(query: { filter => sent })
            .to_return(status: 200, body: list_response.to_json, headers: json_headers)

          perform_with(filter => value)

          expect(request).to have_been_requested
        end
      end

      it 'sends all three alongside the sort and keyset parameters' do
        request = stub_request(:get, request_url)
          .with(query: {
            sort: 'version', order: 'asc', limit: '100', cursor: 'opaque-cursor',
            created_after: '2026-10-28T09:15:30.250000Z', created_before: '2026-11-27T10:00:00.000000Z',
            search: 'core'
          })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(
          sort: 'version', order: 'asc', limit: 100, cursor: 'opaque-cursor',
          created_after: Time.utc(2026, 10, 28, 9, 15, 30.25r), created_before: Time.utc(2026, 11, 27, 10),
          search: 'core'
        )

        expect(request).to have_been_requested
      end

      it 'sends no filter the caller leaves nil' do
        stub_ar_list(body: list_response.to_json)

        perform_with(created_after: nil, created_before: nil, search: nil)

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end

      it "leaves the caller's time in its own zone" do
        stub_request(:get, request_url).with(query: hash_including({}))
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)
        created_before = Time.new(2026, 11, 27, 12, 0, 0, '+02:00')

        perform_with(created_before: created_before)

        expect(created_before.utc_offset).to eq(7200)
      end
    end

    context 'when the repository format is debian' do
      let(:format) { 'debian' }

      let(:list_response) do
        [
          version_response.merge('version' => '1.0-1', 'suite' => 'bookworm', 'architecture' => 'amd64'),
          version_response.merge('version' => '1.0-1', 'suite' => 'trixie', 'architecture' => 'amd64')
        ]
      end

      it 'reads under the debian packages segment and returns the suite of each version', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page.nodes.map(&:suite)).to eq(%w[bookworm trixie])
      end
    end

    context 'when the format is not one the packages endpoint serves' do
      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  # list_segment is the parent collection, parent_key names the consumer's parent-id let, and
  # sub_segment the counted list. request_url is the count route with the query it always sends.
  shared_examples 'a list count read' do |list_segment:, parent_key:, sub_segment:|
    context 'when AR answers 200 with a count' do
      where(:count, :has_more) do
        0    | false
        42   | false
        1000 | false
        1000 | true
      end

      with_them do
        it 'returns the count and whether more rows match', :aggregate_failures do
          stub_request(:get, request_url)
            .to_return(status: 200, body: { count: count, has_more: has_more }.to_json, headers: json_headers)

          result = perform

          expect(result).to be_a(ArtifactRegistry::ListCount)
          expect(result.count).to eq(count)
          expect(result.has_more).to be(has_more)
        end
      end
    end

    context 'when AR answers 404' do
      it 'returns nil, logging the path so a deployment without the count route stays diagnosable' do
        stub_request(:get, request_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(Gitlab::ErrorTracking).to receive(:log_exception).with(
          an_instance_of(described_class::ApiError),
          hash_including(slug: slug, id: public_send(parent_key), path: a_string_ending_with("/#{sub_segment}/count"))
        )

        expect(perform).to be_nil
      end

      it 'returns nil even when the 404 body is empty' do
        stub_request(:get, request_url).to_return(status: 404, body: '')

        expect(perform).to be_nil
      end
    end

    context 'when AR answers any other error status' do
      where(:status, :code, :error_class) do
        401 | 'unauthorized'        | ArtifactRegistry::Client::AuthorizationError
        403 | 'forbidden'           | ArtifactRegistry::Client::AuthorizationError
        403 | 'namespace_suspended' | ArtifactRegistry::Client::NamespaceStateError
        400 | 'bad_request'         | ArtifactRegistry::Client::ApiError
        429 | 'too_many_requests'   | ArtifactRegistry::Client::UnavailableError
        500 | 'internal_error'      | ArtifactRegistry::Client::UnavailableError
        503 | 'service_unavailable' | ArtifactRegistry::Client::UnavailableError
      end

      with_them do
        it 'raises the mapped exception, preserving the status and request_id', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(
            status: status, body: error_envelope(code: code, request_id: 'req-count-id').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-count-id')
          end
        end
      end
    end

    context 'when the GET fails in transport' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries the idempotent GET once and then raises UnavailableError', :aggregate_failures do
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when AR answers a success body the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '[]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"has_more":false}',
        body_class: 'Hash', label: 'no count'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"count":"42","has_more":false}',
        body_class: 'Hash', label: 'a string count'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"count":-1,"has_more":false}',
        body_class: 'Hash', label: 'a negative count'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"count":1001,"has_more":true}',
        body_class: 'Hash', label: 'a count over 1,000'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"count":42}',
        body_class: 'Hash', label: 'no has_more'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"count":42,"has_more":"false"}',
        body_class: 'Hash', label: 'a string has_more'
    end

    context 'when handling the credential' do
      it 'sends the per-user token as a Bearer header, never in the request URI', :aggregate_failures do
        request = stub_request(:get, request_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform

        expect(request).to have_been_requested
        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, request_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end
    end

    context 'when slug or the repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        ''         | 'my-repo'
        '.'        | 'my-repo'
        '..'       | 'my-repo'
        'my-group' | nil
        'my-group' | ''
        'my-group' | '.'
        'my-group' | '..'
      end

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end

    context "when the #{parent_key} is blank or a bare dot-segment" do
      where(parent_key) { [nil, '', '.', '..'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end

    context "when the slug, repository name, and #{parent_key} contain path separators" do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(parent_key) { 'a/b' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/#{list_segment}/a%2Fb/#{sub_segment}/count"
        encoded = stub_request(:get, "#{base_url}/api/v1/#{encoded_path}")
          .with(query: hash_including({}))
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)
        traversed = stub_request(:get,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/#{list_segment}/a/b/#{sub_segment}/count")
          .with(query: hash_including({}))

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#versions_count' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:package_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/packages/#{package_id}/versions/count" }
    let(:list_response) { { 'count' => 42, 'has_more' => false } }

    def perform_with(**arguments)
      client.versions_count(slug: slug, repository_name: name, format: format, package_id: package_id, **arguments)
    end

    def perform
      perform_with
    end

    it_behaves_like 'a list count read', list_segment: 'packages', parent_key: :package_id, sub_segment: 'versions'

    it 'reads the count route with no query when the caller gives no filter' do
      stub_ar_list(body: list_response.to_json)

      perform

      expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made.once
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      it 'reads under the npm packages segment' do
        request = stub_ar_list(body: list_response.to_json)

        perform

        expect(request).to have_been_requested
      end
    end

    context 'with the list filters' do
      where(:filter, :value, :sent) do
        :created_after  | Time.utc(2026, 10, 28, 9, 15, 30.25r)      | '2026-10-28T09:15:30.250000Z'
        :created_before | Time.new(2026, 11, 27, 12, 0, 0, '+02:00') | '2026-11-27T10:00:00.000000Z'
        :search         | 'Core 1.'                                  | 'Core 1.'
      end

      with_them do
        it 'sends the filter alone, a time as a UTC RFC 3339 instant' do
          request = stub_request(:get, request_url)
            .with(query: { filter => sent })
            .to_return(status: 200, body: list_response.to_json, headers: json_headers)

          perform_with(filter => value)

          expect(request).to have_been_requested
        end
      end

      it 'sends all three together' do
        request = stub_request(:get, request_url)
          .with(query: {
            created_after: '2026-10-28T09:15:30.250000Z', created_before: '2026-11-27T10:00:00.000000Z',
            search: 'core'
          })
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)

        perform_with(created_after: Time.utc(2026, 10, 28, 9, 15, 30.25r), created_before: Time.utc(2026, 11, 27, 10),
          search: 'core')

        expect(request).to have_been_requested
      end

      it 'sends no filter the caller leaves nil' do
        stub_ar_list(body: list_response.to_json)

        perform_with(created_after: nil, created_before: nil, search: nil)

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    it 'takes no sort, order, limit, or cursor, which the count route refuses', :aggregate_failures do
      %i[sort order limit cursor].each do |keyword|
        expect { perform_with(keyword => 'x') }.to raise_error(ArgumentError, /unknown keyword: :#{keyword}/)
      end
    end

    context 'when the format is not one the packages endpoint serves' do
      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#versions_selection' do
    let(:format) { 'maven' }
    let(:package_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/packages/#{package_id}/versions" }
    let(:list_query) { { 'sort' => 'created_at', 'order' => 'desc' } }

    def select_with(**arguments)
      client.versions_selection(slug: slug, repository_name: name, format: format, package_id: package_id,
        sort: 'created_at', order: 'desc', **arguments)
    end

    def version_row(index, created_at: '2026-07-03T09:15:00Z', version: "1.0.#{index}")
      { 'id' => Kernel.format('%08d-0000-4000-8000-000000000000', index), 'version' => version,
        'created_at' => created_at }
    end

    # @note Pages the rows as Artifact Registry does: each page's Link header names the next cursor.
    # @return [Array<WebMock::RequestStub>] one stub per page, in read order
    def stub_pages(rows, query: list_query, per_page: 100)
      pages = rows.each_slice(per_page).to_a

      pages.each_with_index.map do |page_rows, index|
        page_query = query.merge('limit' => '100')
        page_query['cursor'] = "cursor-#{index}" if index > 0
        links = []
        links << %(<#{request_url}?cursor=prev-#{index}>; rel="prev") if index > 0
        links << %(<#{request_url}?cursor=cursor-#{index + 1}>; rel="next") if index + 1 < pages.size
        headers = links.empty? ? json_headers : json_headers.merge('Link' => links.join(', '))

        stub_request(:get, request_url).with(query: page_query)
          .to_return(status: 200, body: page_rows.to_json, headers: headers)
      end
    end

    context 'when the list pages' do
      where(:matching, :reads, :selected, :has_more) do
        250  | 3  | 250  | false
        1000 | 10 | 1000 | false
        1001 | 10 | 1000 | true
      end

      with_them do
        it 'reads 100 rows a request, following the cursors, and stops at 1,000', :aggregate_failures do
          pages = stub_pages(Array.new(matching) { |index| version_row(index) })

          selection = select_with

          expect(selection).to be_a(ArtifactRegistry::Selection)
          expect(selection.nodes).to all(be_a(ArtifactRegistry::Version))
          expect(selection.nodes.size).to eq(selected)
          expect(selection.has_more).to be(has_more)
          expect(pages.first(reads)).to all(have_been_requested.once)
          expect(pages.drop(reads)).to all(have_been_requested.times(0))
        end
      end
    end

    it 'stops reading at 1,000 rows when Artifact Registry returns more than the page size', :aggregate_failures do
      pages = stub_pages(Array.new(1800) { |index| version_row(index) }, per_page: 600)

      selection = select_with

      expect(selection.nodes.size).to eq(1000)
      expect(selection.has_more).to be(true)
      expect(pages.first(2)).to all(have_been_requested.once)
      expect(pages.last).not_to have_been_requested
    end

    it 'sends the sort and every filter on each read' do
      query = list_query.merge('created_after' => '2026-07-01T00:00:00.250000Z',
        'created_before' => '2026-07-31T23:59:59.000000Z', 'search' => '1.0')
      pages = stub_pages(Array.new(150) { |index| version_row(index) }, query: query)

      select_with(created_after: Time.utc(2026, 7, 1, 0, 0, 0.25r), created_before: Time.utc(2026, 7, 31, 23, 59, 59),
        search: '1.0')

      expect(pages).to all(have_been_requested.once)
    end

    it 'follows a next link longer than the 500 characters the shared Link parser reads', :aggregate_failures do
      long_link = %(<#{request_url}?search=#{'a' * 600}&cursor=cursor-1>; rel="next")
      stub_request(:get, request_url).with(query: list_query.merge('limit' => '100'))
        .to_return(status: 200, body: Array.new(100) { |index| version_row(index) }.to_json,
          headers: json_headers.merge('Link' => long_link))
      second = stub_request(:get, request_url).with(query: list_query.merge('limit' => '100', 'cursor' => 'cursor-1'))
        .to_return(status: 200, body: [version_row(100)].to_json, headers: json_headers)

      expect(select_with.nodes.size).to eq(101)
      expect(second).to have_been_requested.once
    end

    it 'follows a next link whose rel is not quoted' do
      stub_request(:get, request_url).with(query: list_query.merge('limit' => '100'))
        .to_return(status: 200, body: [version_row(0)].to_json,
          headers: json_headers.merge('Link' => %(<#{request_url}?cursor=cursor-1>; rel=next)))
      second = stub_request(:get, request_url).with(query: list_query.merge('limit' => '100', 'cursor' => 'cursor-1'))
        .to_return(status: 200, body: [version_row(1)].to_json, headers: json_headers)

      expect(select_with.nodes.size).to eq(2)
      expect(second).to have_been_requested.once
    end

    context 'when the next link cannot be read' do
      where(:case_name, :link) do
        'no cursor'                   | '<https://artifact-registry.example.test/a?limit=100>; rel="next"'
        'a URI that does not parse'   | '<https://artifact-registry.example.test/a b?cursor=c>; rel="next"'
        'a bad %-escape in its query' | '<https://artifact-registry.example.test/a?cursor=%G1>; rel="next"'
      end

      with_them do
        it 'raises rather than end the list there' do
          stub_request(:get, request_url).with(query: list_query.merge('limit' => '100'))
            .to_return(status: 200, body: [version_row(0)].to_json, headers: json_headers.merge('Link' => link))

          expect { select_with }.to raise_error(described_class::UnavailableError, /next link with no readable cursor/)
        end
      end
    end

    it 'raises rather than end the list at a Link header naming neither a next nor a prev page' do
      stub_request(:get, request_url).with(query: list_query.merge('limit' => '100'))
        .to_return(status: 200, body: [version_row(0)].to_json,
          headers: json_headers.merge('Link' => %(<#{request_url}?cursor=abc>; rel="self")))

      expect { select_with }.to raise_error(described_class::UnavailableError, /Link header with no next or prev link/)
    end

    it 'raises rather than select a row an earlier page returned' do
      rows = Array.new(150) { |index| version_row(index) }
      rows[120] = version_row(5)
      stub_pages(rows)

      expect { select_with }.to raise_error(described_class::UnavailableError, /repeated row/)
    end

    it 'ignores a prev link it never follows' do
      stub_request(:get, request_url).with(query: list_query.merge('limit' => '100'))
        .to_return(status: 200, body: [version_row(0)].to_json,
          headers: json_headers.merge('Link' => %(<#{request_url}?limit=100>; rel="prev")))

      expect(select_with.nodes.size).to eq(1)
    end

    context 'with filters the rows must fall inside' do
      let(:filter_arguments) do
        { created_after: Time.utc(2026, 7, 1, 0, 0, 0.25r), created_before: Time.utc(2026, 7, 31, 23, 59, 59),
          search: 'RC' }
      end

      let(:query) do
        list_query.merge('created_after' => '2026-07-01T00:00:00.250000Z',
          'created_before' => '2026-07-31T23:59:59.000000Z', 'search' => 'RC')
      end

      where(:case_name, :row) do
        'published before created_after' | { 'created_at' => '2026-06-30T23:59:59Z' }
        'published after created_before' | { 'created_at' => '2026-08-01T00:00:00Z' }
        'with no published time'         | { 'created_at' => nil }
        'whose version lacks the term'   | { 'version' => '2.1.3' }
      end

      with_them do
        it 'raises and reports the row outside them, reading no further page', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          rows = Array.new(250) { |index| version_row(index, version: "1.0.#{index}-rc") }
          rows[150] = rows[150].merge(row)
          pages = stub_pages(rows, query: query)

          expect { select_with(**filter_arguments) }
            .to raise_error(described_class::UnavailableError, /row outside the filters/)
          expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
            an_instance_of(described_class::UnavailableError),
            hash_including(slug: slug, id: package_id, uuid: rows[150]['id'], status: 200)
          ).once
          expect(pages.first(2)).to all(have_been_requested.once)
          expect(pages.last).not_to have_been_requested
        end
      end

      context 'with one date bound' do
        where(:case_name, :bound) do
          'created_after only'  | { created_after: Time.utc(2026, 7, 1) }
          'created_before only' | { created_before: Time.utc(2026, 7, 31) }
        end

        with_them do
          it 'keeps a row inside the bound it sent' do
            sent = bound.to_h { |key, time| [key.to_s, time.iso8601(6)] }
            stub_pages([version_row(0)], query: list_query.merge(sent))

            expect(select_with(**bound).nodes.size).to eq(1)
          end
        end
      end

      it "keeps rows stamped in each bound's own second, matching the term ignoring case" do
        rows = [version_row(0, created_at: '2026-07-01T00:00:00Z', version: 'v1.0-rc'),
          version_row(1, created_at: '2026-07-31T23:59:59Z', version: 'V2.0-RC')]
        stub_pages(rows, query: query)

        expect(select_with(**filter_arguments).nodes.map(&:version)).to eq(%w[v1.0-rc V2.0-RC])
      end
    end

    it 'raises rather than start a later read once its time budget has passed', :aggregate_failures do
      allow(::Gitlab::Metrics::System).to receive(:monotonic_time).and_return(0.0, 11.0)
      pages = stub_pages(Array.new(250) { |index| version_row(index) })

      expect { select_with }.to raise_error(described_class::UnavailableError, /ran past its time budget/)
      expect(pages.first).to have_been_requested.once
      expect(pages.drop(1)).to all(have_been_requested.times(0))
    end

    context 'when a read answers 404' do
      it 'returns nil for the first page' do
        stub_request(:get, request_url).with(query: hash_including('limit' => '100'))
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(select_with).to be_nil
      end

      it 'returns nil for a later page, not part of the list' do
        pages = stub_pages(Array.new(150) { |index| version_row(index) })
        pages[1] = stub_request(:get, request_url)
          .with(query: list_query.merge('limit' => '100', 'cursor' => 'cursor-1'))
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(select_with).to be_nil
      end
    end

    it 'refuses a format the packages endpoint does not serve, before any request' do
      expect { client.versions_selection(slug: slug, repository_name: name, format: 'docker', package_id: package_id) }
        .to raise_error(ArgumentError, /format must be one of/)
    end
  end

  describe '#version' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:artifact_id) { 'v1000-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/versions/#{artifact_id}" }

    let(:artifact_response) do
      {
        'id' => artifact_id,
        'version' => '1.10.0',
        'created_at' => '2026-07-03T09:15:00Z',
        'size' => 987_654,
        'package_id' => 'pkg-0000-0000-0000-000000000000',
        'created_by' => '101',
        'project_id' => '202',
        'git_commit_sha' => 'deadbeefdeadbeefdeadbeefdeadbeefdeadbeef'
      }
    end

    def perform
      client.version(slug: slug, repository_name: name, format: format, version_id: artifact_id)
    end

    it_behaves_like 'a single-artifact read', collection: 'versions'

    context 'when the repository format is maven' do
      it 'reads the version detail path and returns a Version carrying the new readers',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::Version)
        expect(result.id).to eq(artifact_id)
        expect(result.version).to eq('1.10.0')
        expect(result.size).to eq(987_654)
        expect(result.package_id).to eq('pkg-0000-0000-0000-000000000000')
      end

      # size is required in the contract, so a version AR has never sized sends explicit JSON null;
      # package_id and npm_metadata are unconfirmed keys AR does not serialize yet, so they are
      # genuinely absent. Both read nil, and the two cases are shaped as the contract sends them.
      it 'reads a null size and the absent package_id and npm metadata as nil', :aggregate_failures do
        stub_request(:get, request_url).to_return(
          status: 200,
          body: {
            'id' => artifact_id, 'version' => '1.10.0', 'created_at' => '2026-07-03T09:15:00Z',
            'size' => nil, 'last_downloaded_at' => nil, 'created_by' => nil, 'project_id' => nil,
            'git_commit_sha' => nil
          }.to_json,
          headers: json_headers
        )

        result = perform

        expect(result.size).to be_nil
        expect(result.package_id).to be_nil
        expect(result.npm_metadata).to be_nil
      end
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      let(:artifact_response) do
        {
          'id' => artifact_id,
          'version' => '1.10.0',
          'npm_metadata' => { 'description' => 'A design system' }
        }
      end

      it 'reads under the npm versions segment and passes the parsed metadata Hash through',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::Version)
        expect(result.npm_metadata).to eq({ 'description' => 'A design system' })
      end
    end

    context 'when the repository format is debian' do
      let(:format) { 'debian' }

      let(:artifact_response) do
        { 'id' => artifact_id, 'version' => '1.0-1', 'suite' => 'bookworm', 'component' => 'main',
          'architecture' => 'amd64', 'file_name' => 'hello_1.0-1_amd64.deb' }
      end

      it 'reads under the debian versions segment and returns the .deb file name of the version', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: artifact_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result.file_name).to eq('hello_1.0-1_amd64.deb')
      end
    end

    context 'when the format is not one the versions endpoint serves' do
      let(:list_response) { [artifact_response] }

      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#version_statistics' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:version_id) { 'v1000-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/versions/#{version_id}/statistics" }

    let(:statistics_response) { { 'files_count' => 12 } }

    def perform
      client.version_statistics(slug: slug, repository_name: name, format: format, version_id: version_id)
    end

    context 'when the route is served (Phase 8)' do
      it 'reads the statistics path and returns a VersionStatistics carrying files_count',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)

        result = perform

        expect(request).to have_been_requested
        expect(result).to be_a(ArtifactRegistry::VersionStatistics)
        expect(result.files_count).to eq(12)
      end
    end

    context 'when AR answers 404, the outcome while the route is unregistered' do
      # Every 404 shape resolves nil: enveloped, empty-body, and the unparseable-but-JSON body an
      # intermediary sends. AR's middleware rewrites the mux 404 into the envelope, but the client
      # tolerates all three so a middleware change cannot break the read.
      where(:body) do
        [
          '{"error":{"code":"not_found"}}',
          '',
          'not json'
        ]
      end

      with_them do
        it 'returns nil and reports nothing to error tracking, so an unserved count is not a Sentry event',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(:get, request_url).to_return(status: 404, body: body, headers: json_headers)

          expect(perform).to be_nil
          expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
        end
      end
    end

    context 'when the format is debian, which AR serves no statistics route for' do
      let(:format) { 'debian' }

      it 'sends the read and returns nil on the 404', :aggregate_failures do
        request = stub_request(:get, request_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform).to be_nil
        expect(request).to have_been_requested
      end
    end

    context 'when AR answers 501, the outcome once the route is registered ahead of its handler' do
      it 'returns nil rather than raising, though it still emits one terminal error-tracking event',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url)
          .to_return(status: 501, body: error_envelope(code: 'not_implemented').to_json, headers: json_headers)

        expect(perform).to be_nil
        # The field renders an absent count (no raise), but the shared terminal path reports the 501
        # before the rescue swallows it. Diverting that event is the documented follow-up.
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).once
      end
    end

    context 'when AR answers with a mapped error status other than 404 or 501' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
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

    context 'when a transport failure occurs on the GET' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries once and raises UnavailableError rather than resolving nil through the 501 carve-out',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when handling the credential' do
      it 'acquires it for the slug and attaches it as a Bearer header, never in the request URI',
        :aggregate_failures do
        request = stub_request(:get, request_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)

        perform

        expect(request).to have_been_requested
        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:get, request_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end
    end

    context 'when AR answers 200 with a body carrying no files_count' do
      # Unlike a single-artifact read, a hollow body is not a serialization fault here: files_count
      # is a nullable rendered value (S06 criterion 12), so a present object with a nil count is the
      # contract, not a raise. Pinned so a later reviewer does not "correct" it to raise_unexpected.
      it 'returns a present VersionStatistics whose count reads nil', :aggregate_failures do
        stub_request(:get, request_url).to_return(status: 200, body: '{}', headers: json_headers)

        expect(perform).to be_a(ArtifactRegistry::VersionStatistics)
        expect(perform.files_count).to be_nil
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '["oops"]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
    end

    context 'when slug, repository name, or version id is blank or a bare dot-segment' do
      where(:slug, :name, :version_id) do
        nil        | 'my-repo' | 'v1'
        ''         | 'my-repo' | 'v1'
        '.'        | 'my-repo' | 'v1'
        '..'       | 'my-repo' | 'v1'
        'my-group' | nil       | 'v1'
        'my-group' | ''        | 'v1'
        'my-group' | '..'      | 'v1'
        'my-group' | 'my-repo' | nil
        'my-group' | 'my-repo' | ''
        'my-group' | 'my-repo' | '.'
        'my-group' | 'my-repo' | '..'
      end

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

    context 'when the format is not one the versions endpoint serves' do
      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(repository_url)}}).to_return(
            status: 200, body: statistics_response.to_json, headers: json_headers
          )

          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the slug, repository name, and version id contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:version_id) { 'a/b' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/versions/a%2Fb/statistics"
        encoded = stub_request(:get, "#{base_url}/api/v1/#{encoded_path}")
          .to_return(status: 200, body: statistics_response.to_json, headers: json_headers)
        traversed = stub_request(:get,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/versions/a/b/statistics")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  # The 501 carve-out is scoped to #version_statistics: any other read maps 501 to UnavailableError
  # like a 5xx. Asserted on #version to prove the carve-out did not widen the shared mapping.
  describe 'the 501 mapping outside #version_statistics' do
    it 'keeps UnavailableError on #version, so the statistics carve-out is not global' do
      url = "#{repository_url}/maven/versions/v1000-0000-0000-0000-000000000000"
      stub_request(:get, url)
        .to_return(status: 501, body: error_envelope(code: 'not_implemented').to_json, headers: json_headers)

      expect do
        client.version(slug: slug, repository_name: name, format: 'maven',
          version_id: 'v1000-0000-0000-0000-000000000000')
      end.to raise_error(described_class::UnavailableError)
    end
  end

  describe '#version_files' do
    let(:format) { 'maven' }
    let(:http_method) { :get }
    let(:version_id) { 'v1000-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/versions/#{version_id}/files" }
    let(:perform) { perform_with }

    let(:maven_file_response) do
      {
        'id' => 'f1000-0000-0000-0000-000000000000',
        'file_name' => 'payment-core-1.10.0.jar',
        'size' => 987_654,
        'sha256' => 'a' * 64,
        'sha1' => 'b' * 40,
        'sha512' => 'c' * 128,
        'md5' => 'd' * 32
      }
    end

    let(:other_maven_file_response) do
      maven_file_response.merge('id' => 'f0900-0000-0000-0000-000000000000', 'file_name' => 'payment-core-1.10.0.pom')
    end

    let(:list_response) { [maven_file_response, other_maven_file_response] }

    def perform_with(**arguments)
      client.version_files(slug: slug, repository_name: name, format: format, version_id: version_id, **arguments)
    end

    it_behaves_like 'a keyset artifact list read', list_segment: 'versions',
      parent_key: :version_id, sub_segment: 'files'

    context 'when the repository format is maven' do
      it 'reads the files sub-collection and returns MavenFile rows on a Page', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::MavenFile))
        expect(page.nodes.map(&:file_name)).to eq(%w[payment-core-1.10.0.jar payment-core-1.10.0.pom])
      end

      it 'carries the Maven checksum set and a null md5 or omitted created_at read as nil',
        :aggregate_failures do
        stub_ar_list(body: [maven_file_response.merge('md5' => nil)].to_json)

        file = perform.nodes.first

        expect(file.sha1).to eq('b' * 40)
        expect(file.sha512).to eq('c' * 128)
        expect(file.md5).to be_nil
        expect(file.created_at).to be_nil
      end

      # A continuation read whose version was deleted between pages 404s and resolves nil, the same
      # not-found outcome as a first-page read. The connection consumer (Step 6) guards the nil.
      it 'resolves nil when a cursor-supplied continuation read 404s' do
        stub_request(:get, request_url)
          .with(query: hash_including(cursor: 'next-cursor'))
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform_with(cursor: 'next-cursor')).to be_nil
      end
    end

    context 'when the repository format is npm' do
      let(:format) { 'npm' }

      let(:npm_file_response) do
        {
          'id' => 'f1000-0000-0000-0000-000000000000',
          'file_name' => 'ui-components-1.10.0.tgz',
          'size' => 54_321,
          'sha256' => 'a' * 64,
          'created_at' => '2026-07-03T09:15:00Z'
        }
      end

      let(:list_response) { [npm_file_response] }

      it 'reads under the npm versions segment and returns NpmFile rows', :aggregate_failures do
        request = stub_ar_list(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page.nodes).to all(be_a(ArtifactRegistry::NpmFile))
        expect(page.nodes.first.created_at).to eq(DateTime.iso8601('2026-07-03T09:15:00Z'))
      end

      it 'reads a null npm created_at as nil rather than raising' do
        stub_ar_list(body: [npm_file_response.merge('created_at' => nil)].to_json)

        expect(perform.nodes.first.created_at).to be_nil
      end
    end

    context 'when the repository format is debian, whose versions carry no files' do
      let(:format) { 'debian' }

      it_behaves_like 'rejecting an invalid argument before any request'
    end

    context 'when the format is not one the versions endpoint serves' do
      where(:format) { [nil, '', 'docker', 'oci', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#npm_dist_tags' do
    # The format segment is a literal in the method, not a caller argument; this names the single
    # place the spec states it.
    let(:format) { 'npm' }
    let(:http_method) { :get }
    let(:package_id) { 'p1000-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/packages/#{package_id}/tags" }
    let(:perform) { perform_with }

    let(:dist_tag_response) do
      {
        'id' => 't1000-0000-0000-0000-000000000000',
        'name' => 'latest',
        'version_id' => 'v1000-0000-0000-0000-000000000000',
        'version' => '1.10.0'
      }
    end

    let(:other_dist_tag_response) do
      dist_tag_response.merge('id' => 't0900-0000-0000-0000-000000000000', 'name' => 'beta', 'version' => '1.11.0-beta')
    end

    let(:list_response) { [dist_tag_response, other_dist_tag_response] }

    def perform_with(**arguments)
      client.npm_dist_tags(slug: slug, repository_name: name, package_id: package_id, **arguments)
    end

    it_behaves_like 'a keyset artifact list read', list_segment: 'packages',
      parent_key: :package_id, sub_segment: 'tags'

    it 'reads the dist-tag sub-collection under the literal npm segment and returns NpmDistTag rows',
      :aggregate_failures do
      request = stub_ar_list(body: list_response.to_json)

      page = perform

      expect(request).to have_been_requested
      expect(page).to be_a(ArtifactRegistry::Page)
      expect(page.nodes).to all(be_a(ArtifactRegistry::NpmDistTag))
      expect(page.nodes.map(&:name)).to eq(%w[latest beta])
      expect(page.nodes.first.version_id).to eq('v1000-0000-0000-0000-000000000000')
      expect(page.nodes.first.version).to eq('1.10.0')
    end
  end

  describe '#manifests' do
    let(:format) { 'docker' }
    let(:http_method) { :get }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/images/#{image_id}/manifests" }
    let(:default_query) { { include_referrers: 'false' } }

    let(:manifest_response) do
      {
        'id' => 'm1000-0000-0000-0000-000000000000',
        'digest' => 'sha256:aaaa',
        'media_type' => 'application/vnd.oci.image.manifest.v1+json',
        'artifact_type' => nil,
        'subject_digest' => nil,
        'size' => 2048,
        'created_at' => '2026-07-03T09:15:00Z',
        'architecture' => 'amd64',
        'os' => 'linux',
        'os_variant' => nil,
        'tags_count' => 2,
        'referrers_count' => 0,
        'children_count' => 0,
        'tags_preview' => %w[latest v1],
        'parents_preview' => ['sha256:parent'],
        'children_preview' => [
          { 'digest' => 'sha256:child', 'architecture' => 'amd64', 'os' => 'linux', 'os_variant' => nil }
        ]
      }
    end

    let(:other_manifest_response) do
      manifest_response.merge('id' => 'm0900-0000-0000-0000-000000000000', 'digest' => 'sha256:bbbb')
    end

    let(:list_response) { [manifest_response, other_manifest_response] }

    def perform_with(**arguments)
      client.manifests(slug: slug, repository_name: name, format: format, image_id: image_id, **arguments)
    end

    def perform
      perform_with
    end

    # #manifests always sends include_referrers, so the shared keyset example (which asserts a
    # queryless request) does not fit; the equivalent coverage is inlined here.
    def stub_manifests(body:, status: 200, headers: json_headers, query: default_query)
      stub_request(:get, request_url).with(query: query).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns a page of manifests' do
      it 'reads the manifests sub-collection and returns Manifest rows on a Page', :aggregate_failures do
        request = stub_manifests(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::Manifest))
        expect(page.nodes.map(&:digest)).to eq(%w[sha256:aaaa sha256:bbbb])
      end

      it 'exposes the nullable referrer fields without inspecting them', :aggregate_failures do
        stub_manifests(body: [manifest_response].to_json)

        manifest = perform.nodes.first

        expect(manifest.artifact_type).to be_nil
        expect(manifest.subject_digest).to be_nil
        expect(manifest.size).to eq(2048)
      end

      it 'exposes the platform triple and counts the list row carries', :aggregate_failures do
        stub_manifests(body: [manifest_response].to_json)

        manifest = perform.nodes.first

        expect(manifest.architecture).to eq('amd64')
        expect(manifest.os).to eq('linux')
        expect(manifest.os_variant).to be_nil
        expect(manifest.tags_count).to eq(2)
        expect(manifest.referrers_count).to eq(0)
        expect(manifest.children_count).to eq(0)
      end

      it 'exposes the preview arrays the list row carries', :aggregate_failures do
        stub_manifests(body: [manifest_response].to_json)

        manifest = perform.nodes.first

        expect(manifest.tags_preview).to eq(%w[latest v1])
        expect(manifest.parents_preview).to eq(['sha256:parent'])
        expect(manifest.children_preview).to eq(
          [{ 'digest' => 'sha256:child', 'architecture' => 'amd64', 'os' => 'linux', 'os_variant' => nil }]
        )
      end

      it 'drops malformed preview entries and reads an absent preview as nil', :aggregate_failures do
        body = [manifest_response.merge(
          'tags_preview' => ['latest', 123],
          'children_preview' => [{ 'digest' => 'sha256:child' }, 'oops'],
          'parents_preview' => nil
        )]
        stub_manifests(body: body.to_json)

        manifest = perform.nodes.first

        expect(manifest.tags_preview).to eq(['latest'])
        expect(manifest.children_preview).to eq([{ 'digest' => 'sha256:child' }])
        expect(manifest.parents_preview).to be_nil
      end

      it 'returns an empty page for an image that holds no manifests' do
        stub_manifests(body: [].to_json)

        expect(perform.nodes).to eq([])
      end
    end

    context 'when the repository is an oci repository' do
      let(:format) { 'oci' }

      it 'reads under the oci images segment' do
        request = stub_manifests(body: list_response.to_json)

        perform

        expect(request).to have_been_requested
      end
    end

    context 'with the include_referrers argument' do
      it 'sends include_referrers=false when the caller omits it, matching the endpoint default' do
        request = stub_manifests(body: list_response.to_json, query: { include_referrers: 'false' })

        perform

        expect(request).to have_been_requested
      end

      it 'forwards include_referrers=true when the caller passes true' do
        request = stub_manifests(body: list_response.to_json, query: { include_referrers: 'true' })

        perform_with(include_referrers: true)

        expect(request).to have_been_requested
      end

      it 'reads a "false" string as false rather than flipping referrers on' do
        request = stub_manifests(body: list_response.to_json, query: { include_referrers: 'false' })

        perform_with(include_referrers: 'false')

        expect(request).to have_been_requested
      end
    end

    context 'with the sort and order query parameters' do
      it 'forwards sort and order alongside include_referrers and the keyset parameters' do
        request = stub_manifests(
          body: list_response.to_json,
          query: { sort: 'created_at', order: 'asc', limit: '100', cursor: 'opaque-cursor',
                   include_referrers: 'false' }
        )

        perform_with(sort: 'created_at', order: 'asc', limit: 100, cursor: 'opaque-cursor')

        expect(request).to have_been_requested
      end
    end

    context 'with the list filters' do
      where(:filter, :value, :sent) do
        :created_after  | Time.utc(2026, 10, 28, 9, 15, 30.25r)      | '2026-10-28T09:15:30.250000Z'
        :created_before | Time.new(2026, 11, 27, 12, 0, 0, '+02:00') | '2026-11-27T10:00:00.000000Z'
      end

      with_them do
        it 'sends the filter alone beside include_referrers, as a UTC RFC 3339 instant' do
          request = stub_manifests(body: list_response.to_json, query: default_query.merge(filter => sent))

          perform_with(filter => value)

          expect(request).to have_been_requested
        end
      end

      it 'sends both dates alongside the sort and keyset parameters' do
        request = stub_manifests(
          body: list_response.to_json,
          query: default_query.merge(
            sort: 'created_at', order: 'asc', limit: '100', cursor: 'opaque-cursor',
            created_after: '2026-10-28T09:15:30.250000Z', created_before: '2026-11-27T10:00:00.000000Z'
          )
        )

        perform_with(
          sort: 'created_at', order: 'asc', limit: 100, cursor: 'opaque-cursor',
          created_after: Time.utc(2026, 10, 28, 9, 15, 30.25r), created_before: Time.utc(2026, 11, 27, 10)
        )

        expect(request).to have_been_requested
      end

      it 'sends neither date when the caller leaves both nil' do
        request = stub_manifests(body: list_response.to_json)

        perform_with(created_after: nil, created_before: nil)

        expect(request).to have_been_requested
      end

      it 'takes no search, which the manifests list refuses' do
        expect { perform_with(search: 'latest') }.to raise_error(ArgumentError, /unknown keyword: :search/)
      end
    end

    context 'when parsing the Link header for cursors' do
      it 'reads the next and prev cursors from the Link header', :aggregate_failures do
        next_url = "#{request_url}?cursor=#{next_cursor}"
        prev_url = "#{request_url}?cursor=#{prev_cursor}"
        stub_manifests(
          body: list_response.to_json,
          headers: json_headers.merge('Link' => %(<#{next_url}>; rel="next", <#{prev_url}>; rel="prev"))
        )

        page = perform

        expect(page.next_cursor).to eq(next_cursor)
        expect(page.prev_cursor).to eq(prev_cursor)
      end
    end

    context 'when AR returns 404' do
      it 'returns nil rather than raising' do
        stub_manifests(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(perform).to be_nil
      end

      it 'logs the failing image id, so per-image drift stays diagnosable' do
        stub_manifests(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(Gitlab::ErrorTracking).to receive(:log_exception)
          .with(an_instance_of(described_class::ApiError), hash_including(slug: slug, id: image_id))

        expect(perform).to be_nil
      end
    end

    context 'when AR returns a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope request_id and status', :aggregate_failures do
          stub_manifests(status: status, body: error_envelope(request_id: 'req-manifests-id').to_json)

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.request_id).to eq('req-manifests-id')
            expect(error.status).to eq(status)
          end
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises UnavailableError for a 200 that is not an array', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_manifests(body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when the image id is blank or a bare dot-segment' do
      where(:image_id) { [nil, '', '.', '..'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end

    context 'when the format is not one the images endpoint serves' do
      where(:format) { [nil, '', 'maven', 'npm', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end

    context 'when the slug, repository name, and image id contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:image_id) { 'a/b' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/images/a%2Fb/manifests"
        encoded = stub_request(:get, "#{base_url}/api/v1/#{encoded_path}")
          .with(query: default_query)
          .to_return(status: 200, body: list_response.to_json, headers: json_headers)
        traversed = stub_request(:get,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/images/a/b/manifests")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#manifests_count' do
    let(:format) { 'docker' }
    let(:http_method) { :get }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:count_url) { "#{repository_url}/#{format}/images/#{image_id}/manifests/count" }
    let(:request_url) { "#{count_url}?include_referrers=false" }
    let(:list_response) { { 'count' => 42, 'has_more' => false } }

    def perform_with(**arguments)
      client.manifests_count(slug: slug, repository_name: name, format: format, image_id: image_id, **arguments)
    end

    def perform
      perform_with
    end

    def stub_count(query:)
      stub_request(:get, count_url).with(query: query)
        .to_return(status: 200, body: list_response.to_json, headers: json_headers)
    end

    it_behaves_like 'a list count read', list_segment: 'images', parent_key: :image_id, sub_segment: 'manifests'

    context 'when the repository is an oci repository' do
      let(:format) { 'oci' }

      it 'reads under the oci images segment' do
        request = stub_ar_list(body: list_response.to_json)

        perform

        expect(request).to have_been_requested
      end
    end

    context 'with the include_referrers argument' do
      it 'sends include_referrers=false when the caller omits it, matching the manifests list' do
        request = stub_count(query: { include_referrers: 'false' })

        perform

        expect(request).to have_been_requested
      end

      it 'forwards include_referrers=true when the caller passes true' do
        request = stub_count(query: { include_referrers: 'true' })

        perform_with(include_referrers: true)

        expect(request).to have_been_requested
      end

      it 'reads a "false" string as false rather than flipping referrers on' do
        request = stub_count(query: { include_referrers: 'false' })

        perform_with(include_referrers: 'false')

        expect(request).to have_been_requested
      end
    end

    context 'with the list filters' do
      where(:filter, :value, :sent) do
        :created_after  | Time.utc(2026, 10, 28, 9, 15, 30.25r)      | '2026-10-28T09:15:30.250000Z'
        :created_before | Time.new(2026, 11, 27, 12, 0, 0, '+02:00') | '2026-11-27T10:00:00.000000Z'
      end

      with_them do
        it 'sends the filter alone beside include_referrers, as a UTC RFC 3339 instant' do
          request = stub_count(query: { include_referrers: 'false', filter => sent })

          perform_with(filter => value)

          expect(request).to have_been_requested
        end
      end

      it 'sends both dates alongside include_referrers' do
        request = stub_count(query: {
          include_referrers: 'true',
          created_after: '2026-10-28T09:15:30.250000Z', created_before: '2026-11-27T10:00:00.000000Z'
        })

        perform_with(include_referrers: true,
          created_after: Time.utc(2026, 10, 28, 9, 15, 30.25r), created_before: Time.utc(2026, 11, 27, 10))

        expect(request).to have_been_requested
      end

      it 'sends neither date when the caller leaves both nil' do
        request = stub_count(query: { include_referrers: 'false' })

        perform_with(created_after: nil, created_before: nil)

        expect(request).to have_been_requested
      end

      it 'takes no search, which the manifests count refuses' do
        expect { perform_with(search: 'latest') }.to raise_error(ArgumentError, /unknown keyword: :search/)
      end
    end

    it 'takes no sort, order, limit, or cursor, which the count route refuses', :aggregate_failures do
      %i[sort order limit cursor].each do |keyword|
        expect { perform_with(keyword => 'x') }.to raise_error(ArgumentError, /unknown keyword: :#{keyword}/)
      end
    end

    context 'when the format is not one the images endpoint serves' do
      where(:format) { [nil, '', 'maven', 'npm', 'not-a-format'] }

      with_them do
        it_behaves_like 'rejecting an invalid argument before any request'
      end
    end
  end

  describe '#manifests_selection' do
    let(:format) { 'docker' }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:request_url) { "#{repository_url}/#{format}/images/#{image_id}/manifests" }
    let(:list_query) { { 'sort' => 'created_at', 'order' => 'desc', 'include_referrers' => 'false' } }

    def select_with(**arguments)
      client.manifests_selection(slug: slug, repository_name: name, format: format, image_id: image_id,
        sort: 'created_at', order: 'desc', **arguments)
    end

    def manifest_row(index, created_at: '2026-07-03T09:15:00Z')
      { 'id' => Kernel.format('%08d-0000-4000-8000-000000000000', index),
        'digest' => Kernel.format('sha256:%064x', index), 'media_type' => 'application/vnd.oci.image.manifest.v1+json',
        'created_at' => created_at, 'parents_preview' => [Kernel.format('sha256:%064x', 9999)] }
    end

    # @note Pages the rows as Artifact Registry does: each page's Link header names the next cursor.
    # @return [Array<WebMock::RequestStub>] one stub per page, in read order
    def stub_pages(rows, query: list_query)
      pages = rows.each_slice(100).to_a

      pages.each_with_index.map do |page_rows, index|
        page_query = query.merge('limit' => '100')
        page_query['cursor'] = "cursor-#{index}" if index > 0
        links = []
        links << %(<#{request_url}?cursor=prev-#{index}>; rel="prev") if index > 0
        links << %(<#{request_url}?cursor=cursor-#{index + 1}>; rel="next") if index + 1 < pages.size
        headers = links.empty? ? json_headers : json_headers.merge('Link' => links.join(', '))

        stub_request(:get, request_url).with(query: page_query)
          .to_return(status: 200, body: page_rows.to_json, headers: headers)
      end
    end

    it 'reads the manifests 100 at a time, as Manifest rows carrying parents_preview', :aggregate_failures do
      pages = stub_pages(Array.new(150) { |index| manifest_row(index) })

      selection = select_with

      expect(selection.nodes).to all(be_a(ArtifactRegistry::Manifest))
      expect(selection.nodes.size).to eq(150)
      expect(selection.nodes.first.parents_preview).to eq([Kernel.format('sha256:%064x', 9999)])
      expect(selection.has_more).to be(false)
      expect(pages).to all(have_been_requested.once)
    end

    it 'sends include_referrers and both dates on each read' do
      query = list_query.merge('include_referrers' => 'true', 'created_after' => '2026-07-01T00:00:00.000000Z',
        'created_before' => '2026-07-31T23:59:59.000000Z')
      pages = stub_pages(Array.new(150) { |index| manifest_row(index) }, query: query)

      select_with(include_referrers: true, created_after: Time.utc(2026, 7, 1),
        created_before: Time.utc(2026, 7, 31, 23, 59, 59))

      expect(pages).to all(have_been_requested.once)
    end

    context 'with one date bound' do
      where(:case_name, :bound, :outside_at) do
        'created_after only'  | { created_after: Time.utc(2026, 7, 1) }   | '2026-06-30T23:59:59Z'
        'created_before only' | { created_before: Time.utc(2026, 7, 31) } | '2026-07-31T00:00:01Z'
      end

      with_them do
        let(:query) { list_query.merge(bound.to_h { |key, time| [key.to_s, time.iso8601(6)] }) }

        it 'keeps a manifest inside the bound it sent' do
          stub_pages([manifest_row(0)], query: query)

          expect(select_with(**bound).nodes.size).to eq(1)
        end

        it 'raises rather than select a manifest published outside it' do
          stub_pages([manifest_row(0), manifest_row(1, created_at: outside_at)], query: query)

          expect { select_with(**bound) }.to raise_error(described_class::UnavailableError, /row outside the filters/)
        end
      end
    end

    it 'takes no search, which the manifests list refuses' do
      expect { select_with(search: 'latest') }.to raise_error(ArgumentError, /unknown keyword: :search/)
    end
  end

  describe '#manifest' do
    let(:format) { 'docker' }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:digest) { "sha256:#{'1' * 64}" }
    let(:request_url) do
      "#{repository_url}/#{format}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}"
    end

    # The detail resource: every list field plus the four arrays that replace the list previews.
    let(:manifest_response) do
      {
        'id' => 'm1000-0000-0000-0000-000000000000',
        'digest' => digest,
        'media_type' => 'application/vnd.oci.image.index.v1+json',
        'artifact_type' => nil,
        'subject_digest' => nil,
        'size' => 4096,
        'created_at' => '2026-07-03T09:15:00Z',
        'architecture' => nil,
        'os' => nil,
        'os_variant' => nil,
        'tags' => %w[latest 1.2.3],
        'tags_count' => 2,
        'children' => [
          { 'digest' => "sha256:#{'a' * 64}", 'architecture' => 'amd64', 'os' => 'linux', 'os_variant' => nil }
        ],
        'children_count' => 1,
        'parent_digests' => [],
        'parents_count' => 0,
        'referrers_count' => 0,
        'annotations' => { 'org.opencontainers.image.title' => 'demo' }
      }
    end

    def perform
      client.manifest(slug: slug, repository_name: name, format: format, image_id: image_id, digest: digest)
    end

    def stub_manifest(body:, status: 200, headers: json_headers)
      stub_request(:get, request_url).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns the manifest detail' do
      it 'reads it by digest and returns a ManifestDetail carrying the arrays', :aggregate_failures do
        request = stub_manifest(body: manifest_response.to_json)

        detail = perform

        expect(request).to have_been_requested
        expect(detail).to be_a(ArtifactRegistry::ManifestDetail)
        expect(detail.digest).to eq(digest)
        expect(detail.media_type).to eq('application/vnd.oci.image.index.v1+json')
        expect(detail.tags).to eq(%w[latest 1.2.3])
        expect(detail.children_count).to eq(1)
        expect(detail.children.first).to include('architecture' => 'amd64', 'os' => 'linux')
      end

      it 'keeps a null annotations map apart from an empty one', :aggregate_failures do
        stub_manifest(body: manifest_response.merge('annotations' => {}).to_json)
        expect(perform.annotations).to eq({})

        stub_manifest(body: manifest_response.merge('annotations' => nil).to_json)
        expect(perform.annotations).to be_nil
      end

      it 'reads under the oci images segment for an oci repository' do
        format_oci = 'oci'
        url = "#{repository_url}/#{format_oci}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}"
        request = stub_request(:get, url).to_return(status: 200, body: manifest_response.to_json, headers: json_headers)

        client.manifest(slug: slug, repository_name: name, format: format_oci, image_id: image_id, digest: digest)

        expect(request).to have_been_requested
      end

      it "serves a remote repository's contractually-empty readings without inventing values",
        :aggregate_failures do
        remote = manifest_response.merge(
          'annotations' => nil, 'children' => [], 'parent_digests' => [], 'referrers_count' => 0
        )
        stub_manifest(body: remote.to_json)

        detail = perform

        expect(detail.annotations).to be_nil
        expect(detail.children).to eq([])
        expect(detail.parent_digests).to eq([])
        expect(detail.referrers_count).to eq(0)
      end
    end

    context 'when AR returns 404' do
      it 'returns nil rather than raising, and reports nothing to error tracking', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_manifest(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises rather than resolving a hollow manifest present' do
        stub_manifest(body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError)
      end

      # digest and media_type are contract-required identity fields, so a 200 missing either fails
      # loud through the mapped-error channel rather than coercing to a GraphQL non-null error.
      context 'when the body is missing a required identity field' do
        where(:omitted) { %w[id digest media_type] }

        with_them do
          it 'raises the unexpected-success error with one delivery carrying the body class',
            :aggregate_failures do
            allow(Gitlab::ErrorTracking).to receive(:log_exception)
            stub_manifest(body: manifest_response.except(omitted).to_json)

            expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
            expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
              instance_of(described_class::UnavailableError),
              hash_including(status: 200, body_class: 'Hash', slug: slug)
            ).once
          end
        end
      end

      # Present but blank is as hollow as absent, so a key-presence check alone would let these through.
      context 'when a required identity field is present but blank' do
        where(:field, :blank_value) do
          'id'         | nil
          'digest'     | nil
          'media_type' | nil
          'digest'     | ''
          'media_type' | ''
          'media_type' | '  '
        end

        with_them do
          it 'raises the unexpected-success error' do
            stub_manifest(body: manifest_response.merge(field => blank_value).to_json)

            expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
          end
        end
      end
    end

    context 'when AR returns a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception and preserves the envelope status', :aggregate_failures do
          stub_manifest(status: status, body: error_envelope(request_id: 'req-manifest-id').to_json)

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-manifest-id')
          end
        end
      end
    end

    context 'when the repository is a package format' do
      let(:format) { 'maven' }

      it 'raises ArgumentError without contacting AR', :aggregate_failures do
        request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

        expect { perform }.to raise_error(ArgumentError, /format must be one of/)
        expect(request).not_to have_been_requested
      end
    end

    # image_id and digest are user-supplied deep-link values, so a malformed one resolves nil like
    # a real 404 rather than raising, exposing no id-syntax oracle -- the single-read rule.
    context 'when the image id or digest is blank, a bare dot-segment, or over the byte cap' do
      where(:image_id, :digest) do
        nil        | "sha256:#{'1' * 64}"
        ''         | "sha256:#{'1' * 64}"
        '.'        | "sha256:#{'1' * 64}"
        '..'       | "sha256:#{'1' * 64}"
        'img'      | nil
        'img'      | ''
        'img'      | '.'
        'img'      | '..'
        ('a' * (described_class::MAX_DEEP_LINK_BYTES + 1)) | "sha256:#{'1' * 64}"
        'img' | ('b' * (described_class::MAX_DEEP_LINK_BYTES + 1))
      end

      with_them do
        it 'resolves nil without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect(perform).to be_nil
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when slug or repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        '.'        | 'my-repo'
        'my-group' | nil
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError, since a structural segment cannot resolve to not-found', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect { perform }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the digest and image id contain path separators' do
      let(:image_id) { 'a/b' }
      let(:digest) { 'sha256:x/y' }

      it 'percent-encodes each segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded = "#{format}/images/a%2Fb/manifests/sha256%3Ax%2Fy"
        encoded_request = stub_request(:get, "#{repository_url}/#{encoded}")
          .to_return(status: 200, body: manifest_response.to_json, headers: json_headers)
        traversed = stub_request(:get, "#{repository_url}/#{format}/images/a/b/manifests/sha256:x/y")

        perform

        expect(encoded_request).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#manifest_referrers' do
    let(:format) { 'docker' }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:digest) { "sha256:#{'1' * 64}" }
    let(:request_url) do
      "#{repository_url}/#{format}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}/referrers"
    end

    # Every referrers row is itself a manifest-list element.
    let(:referrer_response) do
      {
        'id' => 'r1000-0000-0000-0000-000000000000',
        'digest' => "sha256:#{'a' * 64}",
        'media_type' => 'application/vnd.oci.image.manifest.v1+json',
        'artifact_type' => 'application/vnd.example.sbom',
        'subject_digest' => digest,
        'size' => 512,
        'created_at' => '2026-07-04T09:15:00Z'
      }
    end

    let(:list_response) { [referrer_response] }

    def perform_with(**arguments)
      client.manifest_referrers(
        slug: slug, repository_name: name, format: format, image_id: image_id, digest: digest, **arguments
      )
    end

    def perform
      perform_with
    end

    def stub_referrers(body:, status: 200, headers: json_headers, query: nil)
      request = stub_request(:get, request_url)
      request = request.with(query: query) if query
      request.to_return(status: status, body: body, headers: headers)
    end

    context 'when AR returns a page of referrers' do
      it 'reads the referrers of the manifest and returns Manifest rows on a Page', :aggregate_failures do
        request = stub_referrers(body: list_response.to_json)

        page = perform

        expect(request).to have_been_requested
        expect(page).to be_a(ArtifactRegistry::Page)
        expect(page.nodes).to all(be_a(ArtifactRegistry::Manifest))
        expect(page.nodes.first.subject_digest).to eq(digest)
      end

      it "returns an empty page for a manifest with no referrers, and for a remote repository" do
        stub_referrers(body: [].to_json)

        expect(perform.nodes).to eq([])
      end

      it 'reads under the oci images segment for an oci repository' do
        format_oci = 'oci'
        url = "#{repository_url}/#{format_oci}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}/referrers"
        request = stub_request(:get, url).to_return(status: 200, body: list_response.to_json, headers: json_headers)

        client.manifest_referrers(
          slug: slug, repository_name: name, format: format_oci, image_id: image_id, digest: digest
        )

        expect(request).to have_been_requested
      end
    end

    context 'with keyset parameters' do
      it 'forwards limit and cursor when the caller passes them' do
        request = stub_referrers(body: list_response.to_json, query: { limit: '20', cursor: 'abc' })

        perform_with(limit: 20, cursor: 'abc')

        expect(request).to have_been_requested
      end

      it 'sends no query string when the caller passes neither' do
        stub_referrers(body: list_response.to_json)

        perform

        expect(a_request(:get, request_url).with { |req| req.uri.query.blank? }).to have_been_made
      end
    end

    context 'when parsing the Link header for cursors' do
      it 'reads the next and prev cursors from the Link header onto the Page', :aggregate_failures do
        next_url = "#{request_url}?limit=20&cursor=#{next_cursor}"
        prev_url = "#{request_url}?limit=20&cursor=#{prev_cursor}"
        stub_referrers(
          body: list_response.to_json,
          headers: json_headers.merge('Link' => %(<#{next_url}>; rel="next", <#{prev_url}>; rel="prev"))
        )

        page = perform

        expect(page.next_cursor).to eq(next_cursor)
        expect(page.prev_cursor).to eq(prev_cursor)
      end

      it 'leaves both cursors nil when the response carries no Link header', :aggregate_failures do
        stub_referrers(body: list_response.to_json)

        page = perform

        expect(page.next_cursor).to be_nil
        expect(page.prev_cursor).to be_nil
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises rather than returning a page over a non-array body' do
        stub_referrers(body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError)
      end

      it 'raises rather than mapping an array whose entries are not Hashes' do
        stub_referrers(body: '["oops"]')

        expect { perform }.to raise_error(described_class::UnavailableError)
      end
    end

    context 'when AR returns 404 for an unknown digest' do
      it 'returns nil and logs the drift, carrying both the image id and the digest', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_referrers(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .with(instance_of(described_class::ApiError), hash_including(id: image_id, digest: digest))
      end
    end

    context 'when the repository is a package format' do
      let(:format) { 'npm' }

      it 'raises ArgumentError without contacting AR', :aggregate_failures do
        request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

        expect { perform }.to raise_error(ArgumentError, /format must be one of/)
        expect(request).not_to have_been_requested
      end
    end

    # The image id and digest are the same user-supplied deep-link pair #manifest resolves nil for,
    # so this read shares the not-found semantics rather than raising -- no id-syntax oracle.
    context 'when the image id or digest is blank, a bare dot-segment, or over the byte cap' do
      where(:image_id, :digest) do
        nil   | "sha256:#{'1' * 64}"
        ''    | "sha256:#{'1' * 64}"
        '.'   | "sha256:#{'1' * 64}"
        '..'  | "sha256:#{'1' * 64}"
        'img' | nil
        'img' | ''
        'img' | '.'
        'img' | '..'
        ('a' * (described_class::MAX_DEEP_LINK_BYTES + 1)) | "sha256:#{'1' * 64}"
        'img' | ('b' * (described_class::MAX_DEEP_LINK_BYTES + 1))
      end

      with_them do
        it 'resolves nil without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect(perform).to be_nil
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when slug or repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        '.'        | 'my-repo'
        'my-group' | nil
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError, since a structural segment cannot resolve to not-found', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect { perform }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
        end
      end
    end
  end

  describe '#manifest_payload' do
    let(:format) { 'docker' }
    let(:media_type) { 'application/vnd.docker.distribution.manifest.v2+json' }
    let(:http_method) { :get }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:digest) { "sha256:#{'1' * 64}" }
    let(:request_url) do
      "#{repository_url}/#{format}/images/#{image_id}/manifests/#{ERB::Util.url_encode(digest)}/raw"
    end

    # Pretty-printed, with a trailing newline and non-ASCII UTF-8, so a body that was parsed and
    # re-serialized, trimmed, or transcoded no longer matches it byte for byte.
    let(:payload) do
      <<~JSON
        {
           "schemaVersion": 2,
           "mediaType": "#{media_type}",
           "annotations": {
              "org.opencontainers.image.title": "démo — デモ"
           }
        }
      JSON
    end

    def perform
      client.manifest_payload(slug: slug, repository_name: name, format: format, image_id: image_id, digest: digest)
    end

    # AR serves the payload under its stored media type. The body is stubbed binary, as Net::HTTP
    # reads a body, so a read that transcodes it fails here as it would against AR.
    def stub_raw(status: 200, body: payload.b, headers: { 'Content-Type' => media_type })
      stub_request(:get, request_url).to_return(status: status, body: body, headers: headers)
    end

    context 'when AR serves the payload' do
      where(:format, :media_type) do
        'docker' | 'application/vnd.docker.distribution.manifest.v2+json'
        'docker' | 'application/vnd.docker.distribution.manifest.list.v2+json'
        'oci'    | 'application/vnd.oci.image.manifest.v1+json'
        'oci'    | 'application/vnd.oci.image.index.v1+json'
      end

      with_them do
        # Compared as bytes: the client makes no promise about the string's encoding tag.
        it 'reads the raw route once and returns the body unparsed, byte for byte', :aggregate_failures do
          request = stub_raw

          expect(perform.b).to eq(payload.b)
          expect(request).to have_been_requested
        end
      end
    end

    context 'when the payload is not valid UTF-8' do
      it 'returns the bytes unaltered' do
        invalid = %({"note":"\xFF\xFE"}\n).b
        stub_raw(body: invalid)

        expect(perform.b).to eq(invalid)
      end
    end

    context 'when the body is labelled application/json, which the connection parses' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"schemaVersion":2}',
        body_class: 'Hash'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"schemaVersion":2}'.to_json,
        body_class: 'String', label: 'decoded from a JSON string'

      it 'rejects a decoded JSON string under a charset parameter, which the connection parses too' do
        stub_raw(body: '{"schemaVersion":2}'.to_json, headers: { 'Content-Type' => 'application/json; charset=utf-8' })

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when a success status carries an empty body' do
      # The shared example stubs with json_headers. Here they carry the payload's media type, so the
      # body is refused for being empty rather than for an application/json label.
      let(:json_headers) { { 'Content-Type' => media_type } }

      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '', body_class: 'String',
        label: 'empty'
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'String',
        label: 'empty'
    end

    context 'when a success status carries a whitespace-only body' do
      it 'returns it as received, since only an absent body is refused' do
        stub_raw(body: " \n".b)

        expect(perform.b).to eq(" \n".b)
      end
    end

    context 'when the body is labelled with a type the connection does not parse' do
      where(:headers) do
        [
          [{}],
          [{ 'Content-Type' => 'application/json-patch+json' }],
          [{ 'Content-Type' => 'application/vnd.oci.image.manifest.v1+json; charset=utf-8' }]
        ]
      end

      with_them do
        it 'returns the body unparsed' do
          stub_raw(body: payload.b, headers: headers)

          expect(perform.b).to eq(payload.b)
        end
      end
    end

    context 'when AR answers 404' do
      before do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
      end

      it 'returns nil for the not-found envelope and logs the image id and the digest', :aggregate_failures do
        stub_raw(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .with(instance_of(described_class::ApiError), hash_including(id: image_id, digest: digest))
      end

      # AR wraps its own 404s in the JSON envelope, so a bare one comes from a proxy in front of it.
      it 'returns nil for a bare text/plain 404 from in front of AR and logs the image id and the digest',
        :aggregate_failures do
        stub_raw(status: 404, body: "404 page not found\n", headers: { 'Content-Type' => 'text/plain; charset=utf-8' })

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .with(instance_of(described_class::ApiError), hash_including(id: image_id, digest: digest))
      end
    end

    context 'when AR answers a mapped error status' do
      where(:status, :error_class) do
        401 | ArtifactRegistry::Client::AuthorizationError
        403 | ArtifactRegistry::Client::AuthorizationError
        429 | ArtifactRegistry::Client::UnavailableError
        500 | ArtifactRegistry::Client::UnavailableError
        503 | ArtifactRegistry::Client::UnavailableError
        400 | ArtifactRegistry::Client::ApiError
      end

      with_them do
        it 'raises the mapped exception, preserving the status and the envelope request_id', :aggregate_failures do
          stub_raw(status: status, body: error_envelope(request_id: 'req-payload-id').to_json, headers: json_headers)

          expect { perform }.to raise_error(error_class) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-payload-id')
          end
        end
      end
    end

    context 'when a transport failure occurs' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'retries the GET once and then raises UnavailableError', :aggregate_failures do
        stub_request(:get, request_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, request_url)).to have_been_made.times(retry_options[:max] + 1)
      end
    end

    context 'when handling the credential' do
      it "attaches the viewer's per-user credential as a Bearer header" do
        request = stub_request(:get, request_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 200, body: payload.b, headers: { 'Content-Type' => media_type })

        perform

        expect(request).to have_been_requested
      end
    end

    context 'when the repository is a package format' do
      let(:format) { 'maven' }

      it 'raises ArgumentError without contacting AR', :aggregate_failures do
        request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

        expect { perform }.to raise_error(ArgumentError, /format must be one of/)
        expect(request).not_to have_been_requested
      end
    end

    context 'when the image id or digest is blank, a bare dot-segment, or over the byte cap' do
      where(:image_id, :digest) do
        nil   | "sha256:#{'1' * 64}"
        ''    | "sha256:#{'1' * 64}"
        '.'   | "sha256:#{'1' * 64}"
        '..'  | "sha256:#{'1' * 64}"
        'img' | nil
        'img' | ''
        'img' | '.'
        'img' | '..'
        ('a' * (described_class::MAX_DEEP_LINK_BYTES + 1)) | "sha256:#{'1' * 64}"
        'img' | ('b' * (described_class::MAX_DEEP_LINK_BYTES + 1))
      end

      with_them do
        it 'resolves nil without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect(perform).to be_nil
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when slug or repository name is blank or a bare dot-segment' do
      where(:slug, :name) do
        nil        | 'my-repo'
        '.'        | 'my-repo'
        'my-group' | nil
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError, since a structural segment cannot resolve to not-found', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(base_url)}})

          expect { perform }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the image id and digest contain path separators' do
      let(:image_id) { 'a/b' }
      let(:digest) { 'sha256:x/y' }

      it 'percent-encodes each segment so a value cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:get, "#{repository_url}/#{format}/images/a%2Fb/manifests/sha256%3Ax%2Fy/raw")
          .to_return(status: 200, body: payload.b, headers: { 'Content-Type' => media_type })
        traversed = stub_request(:get, "#{repository_url}/#{format}/images/a/b/manifests/sha256:x/y/raw")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#create_repository' do
    let(:perform) { client.create_repository(slug: slug, name: name, format: 'maven') }
    let(:http_method) { :post }
    let(:request_url) { repositories_url }

    context 'when AR returns 201 with the created repository' do
      it 'POSTs the full body, attaches the Bearer credential, and returns the created Repository',
        :aggregate_failures do
        request = stub_request(:post, repositories_url)
          .with(
            body: {
              name: name,
              format: 'maven',
              kind: 'hosted',
              visibility: 'private',
              description: 'A hosted Maven repository'
            },
            headers: { 'Authorization' => "Bearer #{token}" }
          )
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        result = client.create_repository(
          slug: slug,
          name: name,
          format: 'maven',
          kind: 'hosted',
          visibility: 'private',
          description: 'A hosted Maven repository'
        )

        expect(result).to be_a(ArtifactRegistry::Repository)
        expect(result.name).to eq(name)
        expect(request).to have_been_requested
      end

      it 'omits the optional fields the caller did not provide' do
        request = stub_request(:post, repositories_url)
          .with(body: { name: name, format: 'maven' })
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven')

        expect(request).to have_been_requested
      end
    end

    context 'when the caller supplies remote settings' do
      let(:settings) do
        { url: 'https://upstream.example.test', cache_validity_hours: 24,
          credentials: { username: 'upstream-user', password: 'upstream-secret' } }
      end

      it 'sends the settings object through without interpreting it' do
        request = stub_request(:post, repositories_url)
          .with(body: { name: name, format: 'maven', kind: 'remote', settings: settings })
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'remote', settings: settings)

        expect(request).to have_been_requested
      end

      it 'keeps the settings object when the other optional fields are absent, rather than compacting it away' do
        request = stub_request(:post, repositories_url)
          .with(body: { name: name, format: 'maven', kind: 'remote',
                        settings: { url: 'https://upstream.example.test' } })
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'remote',
          settings: { url: 'https://upstream.example.test' })

        expect(request).to have_been_requested
      end

      it 'does not reach inside the settings object, so a nil nested in it survives as JSON null' do
        request = stub_request(:post, repositories_url)
          .with(body: '{"name":"my-repo","format":"maven","kind":"remote","settings":' \
                  '{"url":"https://upstream.example.test","credentials":null}}')
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'remote',
          settings: { url: 'https://upstream.example.test', credentials: nil })

        expect(request).to have_been_requested
      end
    end

    context 'when the caller supplies an upstream list' do
      let(:upstream_repository_ids) do
        %w[
          01928f3a-7b2c-7d4e-8f5a-000000000003
          01928f3a-7b2c-7d4e-8f5a-000000000001
          01928f3a-7b2c-7d4e-8f5a-000000000002
        ]
      end

      let(:create_virtual) do
        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'virtual',
          upstream_repository_ids: upstream_repository_ids)
      end

      it 'sends the ids on a virtual create in the order given' do
        request = stub_request(:post, repositories_url)
          .with(body: '{"name":"my-repo","format":"maven","kind":"virtual","upstream_repository_ids":' \
                  '["01928f3a-7b2c-7d4e-8f5a-000000000003","01928f3a-7b2c-7d4e-8f5a-000000000001",' \
                  '"01928f3a-7b2c-7d4e-8f5a-000000000002"]}')
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        create_virtual

        expect(request).to have_been_requested
      end

      it 'sends an empty list as an empty array rather than omitting it' do
        request = stub_request(:post, repositories_url)
          .with(body: '{"name":"my-repo","format":"maven","kind":"virtual","upstream_repository_ids":[]}')
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'virtual',
          upstream_repository_ids: [])

        expect(request).to have_been_requested
      end

      it 'omits the key on a virtual create that carries no list' do
        request = stub_request(:post, repositories_url)
          .with(body: '{"name":"my-repo","format":"maven","kind":"virtual"}')
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven', kind: 'virtual')

        expect(request).to have_been_requested
      end

      where(:kind, :settings) do
        nil      | nil
        'hosted' | nil
        'remote' | { url: 'https://upstream.example.test' }
      end

      with_them do
        let(:create_non_virtual) do
          client.create_repository(slug: slug, name: name, format: 'maven', kind: kind, settings: settings,
            upstream_repository_ids: upstream_repository_ids)
        end

        it 'refuses the list on a non-virtual create without contacting AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          expect { create_non_virtual }
            .to raise_error(ArgumentError, 'upstream_repository_ids is only accepted for a virtual repository')
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end

      it 'raises ApiError carrying the upstream id AR refused', :aggregate_failures do
        stub_request(:post, repositories_url).to_return(
          status: 422,
          body: error_envelope(code: 'unprocessable_entity', message: 'upstream repository is not eligible')
            .deep_merge(error: { details: { upstream_repository_id: '01928f3a-7b2c-7d4e-8f5a-000000000001' } })
            .to_json,
          headers: json_headers
        )

        expect { create_virtual }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(422)
          expect(error.code).to eq('unprocessable_entity')
          expect(error.details).to eq({ 'upstream_repository_id' => '01928f3a-7b2c-7d4e-8f5a-000000000001' })
        end
      end

      where(:refused_id) do
        ['01928F3A-7B2C-7D4E-8F5A-000000000001', 'not-a-uuid', ['01928f3a-7b2c-7d4e-8f5a-000000000001']]
      end

      with_them do
        it 'drops a refused upstream id that is not a canonical UUID, since details bypasses the redaction' do
          stub_request(:post, repositories_url).to_return(
            status: 422,
            body: { error: { code: 'unprocessable_entity', message: 'upstream repository is not eligible',
                             details: { upstream_repository_id: refused_id } } }.to_json,
            headers: json_headers
          )

          expect { create_virtual }.to raise_error(described_class::ApiError) do |error|
            expect(error.details).to be_nil
          end
        end
      end
    end

    context 'when the format signs its metadata' do
      let(:key_settings) { { signing_key_id: '01928f3a-7b2c-7d4e-8f5a-000000000001' } }

      where(:format, :settings_keyword, :kind) do
        'rpm'    | :rpm_settings    | nil
        'rpm'    | :rpm_settings    | 'hosted'
        'debian' | :debian_settings | nil
        'debian' | :debian_settings | 'hosted'
      end

      with_them do
        it 'sends the signing key ids as the settings on a hosted create' do
          request = stub_request(:post, repositories_url)
            .with(body: { name: name, format: format, kind: kind, settings: key_settings }.compact)
            .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

          client.create_repository(slug: slug, name: name, format: format, kind: kind,
            settings_keyword => key_settings)

          expect(request).to have_been_requested
        end

        it 'refuses remote settings on a hosted create, without contacting AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          expect do
            client.create_repository(slug: slug, name: name, format: format, kind: kind,
              settings: { url: 'https://upstream.example.test' })
          end.to raise_error(ArgumentError, 'settings is only accepted for a remote repository')
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end

        it 'omits the settings on a hosted create that carries none, so AR selects the default key' do
          request = stub_request(:post, repositories_url)
            .with(body: { name: name, format: format, kind: kind }.compact)
            .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

          client.create_repository(slug: slug, name: name, format: format, kind: kind)

          expect(request).to have_been_requested
        end

        it 'raises InvalidSigningKeyError when AR cannot use the key', :aggregate_failures do
          stub_request(:post, repositories_url).to_return(
            status: 422, body: error_envelope(code: 'invalid_signing_key').to_json, headers: json_headers
          )

          expect { client.create_repository(slug: slug, name: name, format: format, settings_keyword => key_settings) }
            .to raise_error(described_class::InvalidSigningKeyError) do |error|
            expect(error.status).to eq(422)
          end
        end
      end
    end

    context 'when the signing key settings do not fit the repository' do
      let(:key_settings) { { signing_key_id: '01928f3a-7b2c-7d4e-8f5a-000000000001' } }

      where(:settings_keyword, :format, :kind, :message) do
        :rpm_settings    | 'maven'  | nil       | 'rpm_settings is only accepted for a hosted rpm repository'
        :rpm_settings    | 'maven'  | 'hosted'  | 'rpm_settings is only accepted for a hosted rpm repository'
        :rpm_settings    | 'maven'  | 'remote'  | 'rpm_settings is only accepted for a hosted rpm repository'
        :rpm_settings    | 'debian' | nil       | 'rpm_settings is only accepted for a hosted rpm repository'
        :rpm_settings    | 'rpm'    | 'remote'  | 'rpm_settings is only accepted for a hosted rpm repository'
        :rpm_settings    | 'rpm'    | 'virtual' | 'rpm_settings is only accepted for a hosted rpm repository'
        :debian_settings | 'maven'  | nil       | 'debian_settings is only accepted for a hosted debian repository'
        :debian_settings | 'rpm'    | nil       | 'debian_settings is only accepted for a hosted debian repository'
        :debian_settings | 'debian' | 'remote'  | 'debian_settings is only accepted for a hosted debian repository'
        :debian_settings | 'debian' | 'virtual' | 'debian_settings is only accepted for a hosted debian repository'
      end

      with_them do
        it 'refuses them without contacting AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          expect do
            client.create_repository(slug: slug, name: name, format: format, kind: kind,
              settings_keyword => key_settings)
          end.to raise_error(ArgumentError, message)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when settings and rpm_settings are both supplied' do
      it 'refuses them without contacting AR', :aggregate_failures do
        request = stub_request(:post, repositories_url)

        expect do
          client.create_repository(slug: slug, name: name, format: 'rpm',
            settings: { url: 'https://upstream.example.test' }, rpm_settings: { signing_key_id: 'key-a' })
        end.to raise_error(ArgumentError, 'settings is only accepted for a remote repository')
        expect(request).not_to have_been_requested
      end
    end

    context 'when settings and kind disagree' do
      where(:kind) { [nil, 'hosted'] }

      with_them do
        it 'refuses a settings object on a hosted create, without contacting AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          settings = { url: 'https://upstream.example.test' }

          expect { client.create_repository(slug: slug, name: name, format: 'maven', kind: kind, settings: settings) }
            .to raise_error(ArgumentError, 'settings is only accepted for a remote repository')
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end

      it 'refuses a settings object on a virtual rpm create, without contacting AR', :aggregate_failures do
        request = stub_request(:post, repositories_url)

        settings = { signing_key_id: '01928f3a-7b2c-7d4e-8f5a-000000000001' }

        expect { client.create_repository(slug: slug, name: name, format: 'rpm', kind: 'virtual', settings: settings) }
          .to raise_error(ArgumentError, 'settings is only accepted for a remote repository')
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).not_to have_been_requested
      end

      it 'refuses a remote create that carries no settings, without contacting AR', :aggregate_failures do
        request = stub_request(:post, repositories_url)

        expect { client.create_repository(slug: slug, name: name, format: 'maven', kind: 'remote') }
          .to raise_error(ArgumentError, /required for a remote repository/)
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).not_to have_been_requested
      end
    end

    context 'when the slug contains a path separator' do
      let(:slug) { 'grp/x' }

      it 'percent-encodes the slug segment so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:post, "#{base_url}/api/v1/grp%2Fx/repositories")
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)
        traversed = stub_request(:post, "#{base_url}/api/v1/grp/x/repositories")

        client.create_repository(slug: slug, name: name, format: 'maven')

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when slug is blank or a bare dot-segment' do
      where(:slug) { [nil, '..'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { client.create_repository(slug: slug, name: name, format: 'maven') }
            .to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when name is a bare dot-segment' do
      where(:name) { ['.', '..'] }

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          expect { client.create_repository(slug: slug, name: name, format: 'maven') }
            .to raise_error(ArgumentError, /must not be a bare/)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when name contains dot segments without being one' do
      let(:name) { '../evil' }

      it 'sends the name through in the body rather than rejecting it' do
        request = stub_request(:post, repositories_url)
          .with(body: { name: name, format: 'maven' })
          .to_return(status: 201, body: repository_response.to_json, headers: json_headers)

        client.create_repository(slug: slug, name: name, format: 'maven')

        expect(request).to have_been_requested
      end
    end

    context 'when a required body field is blank' do
      where(:name, :format) do
        ''         | 'maven'
        nil        | 'maven'
        'my-repo'  | ''
        'my-repo'  | nil
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          request = stub_request(:post, repositories_url)

          expect { client.create_repository(slug: slug, name: name, format: format) }
            .to raise_error(ArgumentError, /is required/)
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 201, body: '[]', body_class: 'Array'
    end

    context 'when AR returns a mutation validation error' do
      it 'raises ApiError carrying the envelope code, message, status, and request_id', :aggregate_failures do
        stub_request(:post, repositories_url)
          .to_return(
            status: 422,
            body: error_envelope(code: 'unprocessable', message: 'name is taken', request_id: 'req-create').to_json,
            headers: json_headers
          )

        expect { client.create_repository(slug: slug, name: name, format: 'maven') }
          .to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(422)
            expect(error.code).to eq('unprocessable')
            expect(error.message).to include('name is taken')
            expect(error.request_id).to eq('req-create')
          end
      end
    end

    context 'when AR returns 404 (the slug did not resolve to a namespace at AR)' do
      it 'raises ApiError rather than returning nil', :aggregate_failures do
        stub_request(:post, repositories_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect { client.create_repository(slug: slug, name: name, format: 'maven') }
          .to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(404)
          end
      end
    end

    context 'when a transport failure occurs on the POST' do
      it 'does not retry and issues the POST exactly once', :aggregate_failures do
        stub_request(:post, repositories_url).to_timeout

        expect { client.create_repository(slug: slug, name: name, format: 'maven') }
          .to raise_error(described_class::UnavailableError)
        expect(a_request(:post, repositories_url)).to have_been_made.once
      end
    end
  end

  describe '#update_repository' do
    let(:perform) { client.update_repository(slug: slug, name: name, visibility: 'public') }
    let(:http_method) { :patch }
    let(:request_url) { repository_url }

    context 'when AR returns 200 with the updated repository' do
      it 'PATCHes only the mutable fields, attaches the Bearer credential, and returns the updated Repository',
        :aggregate_failures do
        request = stub_request(:patch, repository_url)
          .with(
            body: { visibility: 'public', description: 'Now public' },
            headers: { 'Authorization' => "Bearer #{token}" }
          )
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        result = client.update_repository(slug: slug, name: name, visibility: 'public', description: 'Now public')

        expect(result).to be_a(ArtifactRegistry::Repository)
        expect(request).to have_been_requested
      end

      it 'sends only the mutable fields the caller provided' do
        request = stub_request(:patch, repository_url)
          .with(body: { visibility: 'public' })
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, visibility: 'public')

        expect(request).to have_been_requested
      end

      it 'sends an explicit nil description as JSON null rather than omitting it' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"description":null}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, description: nil)

        expect(request).to have_been_requested
      end
    end

    context 'when the caller supplies remote settings' do
      it 'sends the settings object as the only field, so settings alone is a complete update' do
        settings = { url: 'https://upstream.example.test', cache_validity_hours: 24 }
        request = stub_request(:patch, repository_url)
          .with(body: { settings: settings })
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, settings: settings)

        expect(request).to have_been_requested
      end

      it 'sends the settings object beside the common fields' do
        request = stub_request(:patch, repository_url)
          .with(body: { visibility: 'public', settings: { url: 'https://upstream.example.test' } })
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, visibility: 'public',
          settings: { url: 'https://upstream.example.test' })

        expect(request).to have_been_requested
      end

      it 'omits the credentials key the settings object carries none of, leaving the stored values alone' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"settings":{"cache_validity_hours":24}}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, settings: { cache_validity_hours: 24 })

        expect(request).to have_been_requested
      end

      it 'sends a credentials object the settings object carries, replacing the stored values' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"settings":{"credentials":{"auth_token":"upstream-token"}}}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, settings: { credentials: { auth_token: 'upstream-token' } })

        expect(request).to have_been_requested
      end

      it 'sends an explicit nil credentials as JSON null, which clears the stored values' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"settings":{"credentials":null}}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, settings: { credentials: nil })

        expect(request).to have_been_requested
      end

      it 'refuses an explicit nil settings, which AR rejects, without contacting AR', :aggregate_failures do
        request = stub_request(:patch, repository_url)

        expect { client.update_repository(slug: slug, name: name, settings: nil) }
          .to raise_error(ArgumentError, /settings must not be nil/)
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).not_to have_been_requested
      end

      it 'sends an empty settings object rather than reading it as no field at all' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"settings":{}}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, settings: {})

        expect(request).to have_been_requested
      end
    end

    context 'when the caller supplies rpm settings' do
      it 'sends the signing key ids as the settings, beside the common fields' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"description":"rotated","settings":{"signing_key_id":"key-b","secondary_signing_key_id":null}}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, description: 'rotated',
          rpm_settings: { signing_key_id: 'key-b', secondary_signing_key_id: nil })

        expect(request).to have_been_requested
      end

      it 'refuses an explicit nil, without contacting AR', :aggregate_failures do
        request = stub_request(:patch, repository_url)

        expect { client.update_repository(slug: slug, name: name, rpm_settings: nil) }
          .to raise_error(ArgumentError, 'rpm_settings must not be nil')
        expect(request).not_to have_been_requested
      end

      it 'refuses settings beside them, without contacting AR', :aggregate_failures do
        request = stub_request(:patch, repository_url)

        expect do
          client.update_repository(slug: slug, name: name, settings: { url: 'https://upstream.example.test' },
            rpm_settings: { signing_key_id: 'key-b' })
        end.to raise_error(ArgumentError, 'settings and rpm_settings are mutually exclusive')
        expect(request).not_to have_been_requested
      end
    end

    context 'when the caller supplies an upstream list' do
      let(:update_with_list) do
        client.update_repository(slug: slug, name: name,
          upstream_repository_ids: %w[01928f3a-7b2c-7d4e-8f5a-000000000001])
      end

      it 'sends the ids as the only field, in the order given' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"upstream_repository_ids":["01928f3a-7b2c-7d4e-8f5a-000000000002",' \
                  '"01928f3a-7b2c-7d4e-8f5a-000000000001"]}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name,
          upstream_repository_ids: %w[01928f3a-7b2c-7d4e-8f5a-000000000002 01928f3a-7b2c-7d4e-8f5a-000000000001])

        expect(request).to have_been_requested
      end

      it 'sends the list beside the common fields' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"description":"Now virtual","upstream_repository_ids":' \
                  '["01928f3a-7b2c-7d4e-8f5a-000000000001"]}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, description: 'Now virtual',
          upstream_repository_ids: %w[01928f3a-7b2c-7d4e-8f5a-000000000001])

        expect(request).to have_been_requested
      end

      it 'sends an empty list as an empty array, which dissociates every upstream' do
        request = stub_request(:patch, repository_url)
          .with(body: '{"upstream_repository_ids":[]}')
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)

        client.update_repository(slug: slug, name: name, upstream_repository_ids: [])

        expect(request).to have_been_requested
      end

      it 'refuses an explicit nil list, which AR rejects, without contacting AR', :aggregate_failures do
        request = stub_request(:patch, repository_url)

        expect { client.update_repository(slug: slug, name: name, upstream_repository_ids: nil) }
          .to raise_error(ArgumentError, 'upstream_repository_ids must not be nil')
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).not_to have_been_requested
      end

      it 'raises ApiError carrying the upstream id AR refused', :aggregate_failures do
        stub_ar_patch(
          status: 422,
          body: error_envelope(code: 'unprocessable_entity', message: 'upstream repository is not eligible')
            .deep_merge(error: { details: { upstream_repository_id: '01928f3a-7b2c-7d4e-8f5a-000000000001' } })
            .to_json
        )

        expect { update_with_list }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(422)
          expect(error.details).to eq({ 'upstream_repository_id' => '01928f3a-7b2c-7d4e-8f5a-000000000001' })
        end
      end

      it 'raises ApiError when AR refuses the list on a repository that is not virtual', :aggregate_failures do
        stub_ar_patch(status: 400,
          body: error_envelope(code: 'bad_request', message: 'not a virtual repository').to_json)

        expect { update_with_list }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(400)
          expect(error.details).to be_nil
        end
      end
    end

    context 'when the caller provides no mutable field' do
      it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
        request = stub_request(:patch, repository_url)

        expect { client.update_repository(slug: slug, name: name) }
          .to raise_error(ArgumentError, /at least one mutable field is required/)
        expect(token_exchange).not_to have_received(:token_for)
        expect(request).not_to have_been_requested
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 204, body: '', body_class: 'NilClass'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '"nope"', body_class: 'String'
    end

    context 'when the name contains path traversal characters' do
      let(:name) { '../evil' }

      it 'percent-encodes the name segment so it cannot traverse', :aggregate_failures do
        encoded = stub_request(:patch, "#{base_url}/api/v1/#{slug}/repositories/..%2Fevil")
          .to_return(status: 200, body: repository_response.to_json, headers: json_headers)
        traversed = stub_request(:patch, "#{base_url}/api/v1/#{slug}/evil")

        client.update_repository(slug: slug, name: name, visibility: 'public')

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when slug or name is blank or a bare dot-segment' do
      where(:slug, :name) do
        ''         | 'my-repo'
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { client.update_repository(slug: slug, name: name, visibility: 'public') }
            .to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when AR returns 404' do
      it 'raises ApiError (a genuine not-found), unlike the idempotent delete', :aggregate_failures do
        stub_ar_patch(status: 404, body: error_envelope(code: 'not_found', request_id: 'req-404').to_json)

        expect { client.update_repository(slug: slug, name: name, visibility: 'public') }
          .to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(404)
            expect(error.request_id).to eq('req-404')
          end
      end
    end

    context 'when AR returns a mutation validation error' do
      it 'raises ApiError carrying the envelope', :aggregate_failures do
        stub_ar_patch(status: 422, body: error_envelope(code: 'unprocessable', message: 'invalid update').to_json)

        expect { client.update_repository(slug: slug, name: name, description: 'x') }
          .to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(422)
            expect(error.message).to include('invalid update')
          end
      end
    end

    context 'when a transport failure occurs on the PATCH' do
      it 'does not retry and issues the PATCH exactly once', :aggregate_failures do
        stub_request(:patch, repository_url).to_timeout

        expect { client.update_repository(slug: slug, name: name, visibility: 'public') }
          .to raise_error(described_class::UnavailableError)
        expect(a_request(:patch, repository_url)).to have_been_made.once
      end
    end
  end

  describe '#delete_repository' do
    subject(:result) { client.delete_repository(slug: slug, name: name) }

    context 'when AR returns 204' do
      it 'issues a destructive DELETE with the Bearer credential and returns true', :aggregate_failures do
        request = stub_request(:delete, repository_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" }, query: { destructive: 'true' })
          .to_return(status: 204, body: '', headers: json_headers)

        expect(result).to be(true)
        expect(request).to have_been_requested
      end
    end

    context 'when AR returns 202 because the repository still held artifacts' do
      it 'returns true' do
        stub_ar_delete(status: 202)

        expect(result).to be(true)
      end
    end

    context 'when AR answers another 2xx' do
      it 'raises UnavailableError rather than reading it as a delete' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_delete(status: 200, body: '{}')

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when AR returns 404 (idempotent delete)' do
      it 'returns false without a report when the envelope confirms the not-found', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_delete(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect(result).to be(false)
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end

      it 'raises ApiError when the 404 body is empty', :aggregate_failures do
        stub_ar_delete(status: 404, body: '')

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(404)
          expect(error.code).to be_nil
        end
      end

      it 'raises ApiError when an intermediary returns an HTML 404 with no error envelope' do
        stub_request(:delete, repository_url)
          .with(query: { destructive: 'true' })
          .to_return(status: 404, body: '<html>404 Not Found</html>', headers: { 'Content-Type' => 'text/html' })

        expect { result }.to raise_error(described_class::ApiError)
      end
    end

    context 'when AR returns 409' do
      it 'raises ApiError without a report rather than treating it as a successful delete', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_delete(status: 409, body: error_envelope(code: 'conflict', message: 'not empty').to_json)

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(409)
          expect(error.message).to include('not empty')
        end
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when AR returns 400 because the delete contract no longer accepts the request' do
      it 'reports the rejection to error tracking and raises ApiError', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_ar_delete(
          status: 400,
          body: error_envelope(code: 'bad_request', message: 'destructive is required', request_id: 'req-400').to_json
        )

        expect { result }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(400)
          expect(error.code).to eq('bad_request')
        end
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(described_class::ApiError),
          hash_including(url: base_url, method: :delete, status: 400, code: 'bad_request', request_id: 'req-400',
            slug: slug)
        )
      end
    end

    context 'when the name contains a path separator' do
      let(:name) { 'evil/segment' }

      it 'percent-encodes the name segment so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:delete, "#{base_url}/api/v1/#{slug}/repositories/evil%2Fsegment")
          .with(query: { destructive: 'true' })
          .to_return(status: 204, body: '', headers: json_headers)
        traversed = stub_request(:delete, "#{base_url}/api/v1/#{slug}/evil/segment")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when slug or name is blank or a bare dot-segment' do
      where(:slug, :name) do
        ''         | 'my-repo'
        'my-group' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when a transport failure occurs on the DELETE' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      # DELETE left faraday-retry's allowlist so a replayed eviction cannot report 404 for a delete
      # that succeeded. The cost lands here: a lost response on a successful repository delete now
      # raises instead of being recovered by the replay's 404.
      it 'does not retry and issues the DELETE exactly once', :aggregate_failures do
        stub_request(:delete, repository_url).with(query: { destructive: 'true' }).to_timeout

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(a_request(:delete, repository_url).with(query: { destructive: 'true' })).to have_been_made.once
      end
    end
  end

  # The subset bulk-delete contract #bulk_delete_versions and #bulk_delete_manifests share. The
  # caller defines result, call_with(**extra), entries, entries_of(count) and bulk_delete_url.
  shared_examples 'a bulk subset delete' do |list_key:, formats:, sample_entry:, other_format:, format_error:|
    def stub_bulk_delete(status:, body: '')
      stub_request(:post, bulk_delete_url).to_return(status: status, body: body, headers: json_headers)
    end

    context 'when AR accepts the batch' do
      where(:format) { formats }

      with_them do
        it "posts the list under #{list_key} to the nested bulk route, and returns nil", :aggregate_failures do
          # Pinned as a literal so a stray key, delete_all included, cannot ride along.
          request = stub_request(:post, bulk_delete_url)
            .with(body: %({"#{list_key}":#{entries.to_json}}), headers: { 'Authorization' => "Bearer #{token}" })
            .to_return(status: 202, body: '', headers: json_headers)

          expect(result).to be_nil
          expect(request).to have_been_requested
        end
      end
    end

    context 'when AR answers the batch with its deleted count' do
      where(:deleted_count) { [0, 1] }

      with_them do
        it 'returns the count' do
          stub_bulk_delete(status: 202, body: { deleted_count: deleted_count }.to_json)

          expect(result).to eq(deleted_count)
        end
      end
    end

    context 'when AR answers the batch with no body' do
      # The transport parses an empty JSON-typed body to nil and leaves an untyped one an empty string.
      where(:content_type) { ['application/json', nil] }

      with_them do
        it 'returns no count' do
          stub_request(:post, bulk_delete_url)
            .to_return(status: 202, body: '', headers: { 'Content-Type' => content_type }.compact)

          expect(result).to be_nil
        end
      end
    end

    context 'when AR answers the batch with an object carrying no deleted count' do
      it 'raises UnavailableError rather than reporting no count' do
        stub_bulk_delete(status: 202, body: '{}')

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when AR answers the batch with a body the outcome does not allow' do
      where(:body) do
        [
          '[]', '{"deleted_count":null}', '{"deleted_count":-1}', '{"deleted_count":1001}',
          '{"deleted_count":1.5}', '{"deleted_count":"2"}'
        ]
      end

      with_them do
        it 'raises UnavailableError rather than reporting a count' do
          stub_bulk_delete(status: 202, body: body)

          expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
        end
      end
    end

    it 'takes no delete_all, so a whole-collection delete cannot be requested' do
      expect { call_with(delete_all: true) }.to raise_error(ArgumentError, /unknown keyword: :delete_all/)
    end

    context 'when the list is within the cap' do
      where(:count) { [1, 1000] }

      with_them do
        let(:entries) { entries_of(count) }

        it 'sends the list as given' do
          request = stub_request(:post, bulk_delete_url)
            .with(body: { list_key => entries }.to_json)
            .to_return(status: 202, body: '', headers: json_headers)

          result

          expect(request).to have_been_requested
        end
      end
    end

    context 'when the list repeats an entry' do
      let(:entries) { entries_of(1) * 2 }

      it 'relays the list unchanged, since AR counts repeats as sent and applies the list as a set' do
        request = stub_request(:post, bulk_delete_url)
          .with(body: { list_key => entries }.to_json)
          .to_return(status: 202, body: '', headers: json_headers)

        result

        expect(request).to have_been_requested
      end
    end

    context 'when the list is not an array of 1 to 1000 entries' do
      # case_name labels the rows; without it rspec-parameterized names each example after the
      # inspected value, which for the over-cap row is 1001 entries.
      where(:case_name, :entries) do
        [
          ['an empty list', []],
          # Repeats count toward the cap as sent, so one entry repeated is enough to exceed it.
          ['a list over the cap', [sample_entry] * 1001],
          ['a scalar', sample_entry],
          ['nil', nil]
        ]
      end

      with_them do
        it 'refuses the list before any request', :aggregate_failures do
          request = stub_bulk_delete(status: 202)

          expect { result }.to raise_error(ArgumentError, "#{list_key} must carry between 1 and 1000 entries")
          expect(token_exchange).not_to have_received(:token_for)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when AR refuses the batch (400, 404 and 413)' do
      # 400 covers entry syntax, which only AR checks; 404 (unknown repository) stays an error, not nil,
      # so a delete that never happened is no success; 413 bounds bytes, not the local entry count.
      where(:status) { [400, 404, 413] }

      with_them do
        it 'raises ApiError carrying the status, having issued the request', :aggregate_failures do
          request = stub_bulk_delete(status: status, body: error_envelope(request_id: 'req-bulk-id').to_json)

          expect { result }.to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(status)
            expect(error.request_id).to eq('req-bulk-id')
          end
          expect(request).to have_been_requested
        end
      end
    end

    context 'when AR refuses the write (401 and 403)' do
      # AuthorizationError descends from Error, not ApiError, so a caller rescuing ApiError to report
      # a failed delete does not catch it.
      where(:status) { [401, 403] }

      with_them do
        it 'raises AuthorizationError, not ApiError, and reports the auth failure once', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_bulk_delete(status: status, body: error_envelope(code: 'forbidden').to_json)

          expect { result }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error).not_to be_a(described_class::ApiError)
          end
          expect_auth_failure_reported_once(status)
        end
      end
    end

    context 'when the job backend cannot take the enqueue (503)' do
      # A bulk 503 means no job was recorded, which is what makes resubmitting the batch safe.
      it 'raises UnavailableError' do
        stub_bulk_delete(status: 503, body: error_envelope(code: 'service_unavailable').to_json)

        expect { result }.to raise_error(described_class::UnavailableError)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises UnavailableError rather than reading another 2xx as acceptance' do
        stub_bulk_delete(status: 200, body: '{}')

        expect { result }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context "when the format is #{other_format}" do
      let(:format) { other_format }

      it 'raises ArgumentError before any request', :aggregate_failures do
        expect { result }.to raise_error(ArgumentError, format_error)
        expect(token_exchange).not_to have_received(:token_for)
      end
    end

    context 'when a transport failure occurs on the POST' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      # POST is outside RETRY_OPTIONS[:methods], so the transport never replays the batch.
      it 'does not retry the bulk delete and issues the POST exactly once', :aggregate_failures do
        stub_request(:post, bulk_delete_url).to_timeout

        expect { result }.to raise_error(described_class::UnavailableError)
        expect(a_request(:post, bulk_delete_url)).to have_been_made.once
      end
    end
  end

  describe '#bulk_delete_versions' do
    let(:format) { 'maven' }
    let(:package_id) { 'pkg-1' }
    let(:entries) { entries_of(2) }
    let(:bulk_delete_url) do
      "#{repository_url}/#{format}/packages/#{package_id}/versions/bulk_delete"
    end

    subject(:result) { call_with }

    def call_with(**extra)
      client.bulk_delete_versions(
        slug: slug, repository_name: name, format: format, package_id: package_id, version_ids: entries, **extra
      )
    end

    # Canonical UUIDs, the only entries AR accepts. Kernel.format, since let(:format) shadows the helper.
    def entries_of(count)
      Array.new(count) { |i| Kernel.format('a1b2c3d4-0000-4000-8000-%012d', i) }
    end

    it_behaves_like 'a bulk subset delete',
      list_key: :version_ids, formats: %w[maven npm debian go], sample_entry: 'a1b2c3d4-0000-4000-8000-000000000001',
      other_format: 'docker', format_error: 'format must be one of: maven, npm, debian, rpm, go'

    context 'when a structural segment is blank or a bare dot-segment' do
      where(:slug, :name, :package_id) do
        ''         | 'my-repo' | 'pkg-1'
        'my-group' | ''        | 'pkg-1'
        'my-group' | 'my-repo' | ''
        'my-group' | 'my-repo' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when the package id contains a path separator' do
      let(:package_id) { 'evil/segment' }

      it 'percent-encodes the id so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:post,
          "#{repository_url}/#{format}/packages/evil%2Fsegment/versions/bulk_delete")
          .to_return(status: 202, body: '', headers: json_headers)
        traversed = stub_request(:post,
          "#{repository_url}/#{format}/packages/evil/segment/versions/bulk_delete")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  describe '#bulk_delete_manifests' do
    let(:format) { 'docker' }
    let(:image_id) { 'img-1' }
    let(:entries) { entries_of(2) }
    let(:bulk_delete_url) do
      "#{repository_url}/#{format}/images/#{image_id}/manifests/bulk_delete"
    end

    subject(:result) { call_with }

    def call_with(**extra)
      client.bulk_delete_manifests(
        slug: slug, repository_name: name, format: format, image_id: image_id, digests: entries, **extra
      )
    end

    # Canonical sha256 digests, the only entries AR accepts.
    def entries_of(count)
      Array.new(count) { |i| Kernel.format('sha256:%064x', i) }
    end

    it_behaves_like 'a bulk subset delete',
      list_key: :digests, formats: %w[docker oci], sample_entry: "sha256:#{'a' * 64}",
      other_format: 'maven', format_error: 'format must be one of: docker, oci'

    context 'when a structural segment is blank or a bare dot-segment' do
      where(:slug, :name, :image_id) do
        ''         | 'my-repo' | 'img-1'
        'my-group' | ''        | 'img-1'
        'my-group' | 'my-repo' | ''
        'my-group' | 'my-repo' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { result }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
        end
      end
    end

    context 'when the image id contains a path separator' do
      let(:image_id) { 'evil/segment' }

      it 'percent-encodes the id so it cannot smuggle extra path segments', :aggregate_failures do
        encoded = stub_request(:post,
          "#{repository_url}/#{format}/images/evil%2Fsegment/manifests/bulk_delete")
          .to_return(status: 202, body: '', headers: json_headers)
        traversed = stub_request(:post,
          "#{repository_url}/#{format}/images/evil/segment/manifests/bulk_delete")

        result

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end
  end

  shared_examples 'a single container artifact delete' do |id_argument:|
    def stub_member_delete(status:, body: '')
      stub_request(:delete, delete_url).to_return(status: status, body: body, headers: json_headers)
    end

    context 'when AR accepts the delete' do
      where(:format) { %w[docker oci] }

      with_them do
        it 'issues the delete under the image the caller named, and returns nil', :aggregate_failures do
          request = stub_request(:delete, delete_url)
            .with(headers: { 'Authorization' => "Bearer #{token}" })
            .to_return(status: 202, body: '', headers: json_headers)

          expect(perform).to be_nil
          expect(request).to have_been_requested
        end
      end

      it 'treats the empty body as the whole outcome rather than parsing a payload', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_member_delete(status: 202)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when the segment resolves to nothing (404)' do
      where(:member_id) do
        [
          ref(:resolvable_member_id),
          ref(:malformed_member_id)
        ]
      end

      with_them do
        it 'raises ApiError carrying the 404 rather than a validation error', :aggregate_failures do
          stub_member_delete(status: 404, body: error_envelope(code: 'not_found').to_json)

          expect { perform }.to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(404)
            expect(error.code).to eq('not_found')
          end
        end
      end
    end

    context 'when AR refuses the write (401 and 403)' do
      where(:status) { [401, 403] }

      with_them do
        it 'raises AuthorizationError, not ApiError, and reports the auth failure once', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_member_delete(status: status, body: error_envelope(code: 'forbidden').to_json)

          expect { perform }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error).not_to be_a(described_class::ApiError)
          end
          expect_auth_failure_reported_once(status)
        end
      end
    end

    context 'when AR cannot answer the delete (500 and 503)' do
      where(:status) { [500, 503] }

      with_them do
        it 'raises UnavailableError and redacts an echoed credential in both errors', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          echoed = "rejected: Authorization: Bearer #{jwt_credential}"
          stub_member_delete(status: status, body: error_envelope(message: echoed).to_json)

          expect { perform }.to raise_error(described_class::UnavailableError) do |error|
            expect(error.message).to include('Bearer [REDACTED]')
            expect(error.message).not_to include(jwt_credential)
          end
          expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
            expect(logged.message).not_to include(jwt_credential)
          end
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises UnavailableError rather than reading another 2xx as acceptance' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_member_delete(status: 200, body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when the format is not a container format' do
      where(:format) { %w[maven npm conda] }

      with_them do
        it 'raises ArgumentError naming only the container formats, before any request', :aggregate_failures do
          expect { perform }.to raise_error(ArgumentError, 'format must be one of: docker, oci')
          expect(token_exchange).not_to have_received(:token_for)
          expect(a_request(:any, %r{\A#{Regexp.escape(base_url)}})).not_to have_been_made
        end
      end
    end

    context 'when a path segment is blank or a bare dot-segment' do
      where(:slug, :name, :image_id, :member_id) do
        ''         | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000' | ref(:resolvable_member_id)
        'my-group' | ''        | 'a1b2c3d4-0000-0000-0000-000000000000' | ref(:resolvable_member_id)
        'my-group' | '..'      | 'a1b2c3d4-0000-0000-0000-000000000000' | ref(:resolvable_member_id)
        'my-group' | 'my-repo' | ''                                     | ref(:resolvable_member_id)
        'my-group' | 'my-repo' | '..'                                   | ref(:resolvable_member_id)
        'my-group' | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000' | nil
        'my-group' | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000' | ''
        'my-group' | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(a_request(:any, %r{\A#{Regexp.escape(base_url)}})).not_to have_been_made
        end
      end

      context 'when the member segment is blank' do
        let(:member_id) { '' }

        it "names #{id_argument} and sends nothing at the sub-collection route", :aggregate_failures do
          request = stub_request(:delete, "#{repository_url}/#{format}/images/#{image_id}/#{sub_collection}/")

          expect { perform }.to raise_error(ArgumentError, "#{id_argument} is required")
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the path segments contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:image_id) { 'i/d' }
      let(:member_id) { 'a/b' }

      it 'percent-encodes every path segment so a value cannot smuggle extra segments', :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/images/i%2Fd/#{sub_collection}/a%2Fb"
        encoded = stub_request(:delete, "#{base_url}/api/v1/#{encoded_path}")
          .to_return(status: 202, body: '', headers: json_headers)
        traversed = stub_request(:delete,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/images/i/d/#{sub_collection}/a/b")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when handling the credential' do
      it 'attaches it as a Bearer header, never in the request URI', :aggregate_failures do
        stub_member_delete(status: 202)

        perform

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:delete, delete_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end
    end

    context 'when a transport failure occurs on the DELETE' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'does not retry and issues the DELETE exactly once', :aggregate_failures do
        stub_request(:delete, delete_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:delete, delete_url)).to have_been_made.once
      end
    end
  end

  describe '#delete_manifest' do
    let(:format) { 'docker' }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:delete_url) do
      "#{repository_url}/#{format}/images/#{image_id}/#{sub_collection}/#{ERB::Util.url_encode(member_id)}"
    end

    let(:sub_collection) { 'manifests' }
    let(:resolvable_member_id) { "sha256:#{'1' * 64}" }
    let(:malformed_member_id) { 'not-a-digest' }
    let(:member_id) { resolvable_member_id }
    let(:parents) { ["sha256:#{'a' * 64}", "sha256:#{'b' * 64}"] }

    def perform
      client.delete_manifest(
        slug: slug, repository_name: name, format: format, image_id: image_id, digest: member_id
      )
    end

    def stub_manifest_conflict(details)
      body = { error: { code: 'conflict', message: 'the manifest is indexed by another manifest',
                        request_id: 'req-conflict-id', details: details } }

      stub_request(:delete, delete_url).to_return(status: 409, body: body.to_json, headers: json_headers)
    end

    it_behaves_like 'a single container artifact delete', id_argument: :digest

    context 'when another manifest indexes the target (409)' do
      it 'raises ApiError carrying the blocking digests rather than stripping them', :aggregate_failures do
        stub_manifest_conflict({ parents: parents })

        expect { perform }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(409)
          expect(error.code).to eq('conflict')
          expect(error.details).to eq({ 'parents' => parents })
        end
      end

      it 'carries a non-canonical digest too, which a UUID predicate would silently drop' do
        non_canonical = ["sha512:#{'C' * 128}"]
        stub_manifest_conflict({ parents: non_canonical })

        expect { perform }.to raise_error(described_class::ApiError) do |error|
          expect(error.details).to eq({ 'parents' => non_canonical })
        end
      end

      it 'drops a parents entry that is not digest-shaped, since details bypasses the redaction' do
        stub_manifest_conflict({ parents: [parents.first, "Bearer #{jwt_credential}"] })

        expect { perform }.to raise_error(described_class::ApiError) do |error|
          expect(error.details).to be_nil
        end
      end

      where(:details) { [{}, { parents: [] }, { other_key: parents }] }

      with_them do
        it 'raises without inventing digests when the details carry none', :aggregate_failures do
          stub_manifest_conflict(details)

          expect { perform }.to raise_error(described_class::ApiError) do |error|
            expect(error.status).to eq(409)
            expect(error.details).to be_nil
          end
        end
      end
    end
  end

  describe '#delete_container_tag' do
    let(:format) { 'docker' }
    let(:image_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:delete_url) do
      "#{repository_url}/#{format}/images/#{image_id}/#{sub_collection}/#{ERB::Util.url_encode(member_id)}"
    end

    let(:sub_collection) { 'tags' }
    let(:resolvable_member_id) { 'v1.2.3' }
    let(:malformed_member_id) { '-leading-hyphen' }
    let(:member_id) { resolvable_member_id }

    def perform
      client.delete_container_tag(
        slug: slug, repository_name: name, format: format, image_id: image_id, tag_name: member_id
      )
    end

    it_behaves_like 'a single container artifact delete', id_argument: :tag_name
  end

  shared_examples 'a single package artifact delete' do |id_argument:|
    let(:format) { 'maven' }
    let(:artifact_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:delete_url) { "#{repository_url}/#{format}/#{collection}/#{artifact_id}" }

    def stub_single_delete(status:, body: '')
      stub_request(:delete, delete_url).to_return(status: status, body: body, headers: json_headers)
    end

    context 'when AR accepts the delete' do
      where(:format) { %w[maven npm debian go] }

      with_them do
        it 'issues the delete under the format segment the caller passed, and returns nil',
          :aggregate_failures do
          request = stub_request(:delete, delete_url)
            .with(headers: { 'Authorization' => "Bearer #{token}" })
            .to_return(status: 202, body: '', headers: json_headers)

          expect(perform).to be_nil
          expect(request).to have_been_requested
        end
      end

      it 'treats the empty body as the whole outcome rather than parsing a payload',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_single_delete(status: 202)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when the artifact is already gone (404)' do
      it 'raises ApiError carrying the status rather than resolving nil', :aggregate_failures do
        stub_single_delete(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect { perform }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(404)
          expect(error.code).to eq('not_found')
        end
      end
    end

    context 'when AR refuses the write (401 and 403)' do
      where(:status) { [401, 403] }

      with_them do
        it 'raises AuthorizationError, not ApiError, and reports the auth failure once', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_single_delete(status: status, body: error_envelope(code: 'forbidden').to_json)

          expect { perform }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error).not_to be_a(described_class::ApiError)
          end
          expect_auth_failure_reported_once(status)
        end
      end
    end

    context 'when AR cannot answer the delete (500 and 503)' do
      where(:status) { [500, 503] }

      with_them do
        it 'raises UnavailableError and redacts an echoed credential in both errors',
          :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          echoed = "rejected: Authorization: Bearer #{jwt_credential}"
          stub_single_delete(status: status, body: error_envelope(message: echoed).to_json)

          expect { perform }.to raise_error(described_class::UnavailableError) do |error|
            expect(error.message).to include('Bearer [REDACTED]')
            expect(error.message).not_to include(jwt_credential)
          end
          expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
            expect(logged.message).not_to include(jwt_credential)
          end
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises UnavailableError rather than reading another 2xx as acceptance' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_single_delete(status: 200, body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when the format is not a package format' do
      where(:format) { %w[docker oci conda] }

      with_them do
        it 'raises ArgumentError naming only the package formats, before any request',
          :aggregate_failures do
          expect { perform }.to raise_error(ArgumentError, 'format must be one of: maven, npm, debian, rpm, go')
          expect(token_exchange).not_to have_received(:token_for)
          expect(a_request(:any, %r{\A#{Regexp.escape(base_url)}})).not_to have_been_made
        end
      end
    end

    context 'when slug, the repository name, or the id is blank or a bare dot-segment' do
      where(:slug, :name, :artifact_id) do
        ''         | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | ''        | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | '..'      | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | 'my-repo' | nil
        'my-group' | 'my-repo' | ''
        'my-group' | 'my-repo' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(a_request(:any, %r{\A#{Regexp.escape(base_url)}})).not_to have_been_made
        end
      end

      context 'when the id is blank' do
        let(:artifact_id) { '' }

        it "names #{id_argument} and sends nothing at the collection route", :aggregate_failures do
          request = stub_request(:delete, "#{repository_url}/#{format}/#{collection}/")

          expect { perform }.to raise_error(ArgumentError, "#{id_argument} is required")
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when the slug, the repository name, and the id contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:artifact_id) { 'a/b' }

      it 'percent-encodes each path segment so a value cannot smuggle extra path segments',
        :aggregate_failures do
        encoded_path = "grp%2Fx/repositories/evil%2Fsegment/#{format}/#{collection}/a%2Fb"
        encoded = stub_request(:delete, "#{base_url}/api/v1/#{encoded_path}")
          .to_return(status: 202, body: '', headers: json_headers)
        traversed = stub_request(:delete,
          "#{base_url}/api/v1/grp/x/repositories/evil/segment/#{format}/#{collection}/a/b")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when handling the credential' do
      it 'attaches it as a Bearer header, never in the request URI', :aggregate_failures do
        stub_single_delete(status: 202)

        perform

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:delete, delete_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end
    end

    context 'when a transport failure occurs on the DELETE' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'does not retry and issues the DELETE exactly once', :aggregate_failures do
        stub_request(:delete, delete_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:delete, delete_url)).to have_been_made.once
      end
    end
  end

  describe '#delete_version' do
    let(:collection) { 'versions' }

    def perform
      client.delete_version(slug: slug, repository_name: name, format: format, version_id: artifact_id)
    end

    it_behaves_like 'a single package artifact delete', id_argument: :version_id
  end

  describe '#delete_npm_dist_tag' do
    let(:tag_id) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:delete_url) { "#{repository_url}/npm/tags/#{tag_id}" }

    def perform
      client.delete_npm_dist_tag(slug: slug, repository_name: name, tag_id: tag_id)
    end

    def stub_dist_tag_delete(status:, body: '')
      stub_request(:delete, delete_url).to_return(status: status, body: body, headers: json_headers)
    end

    context 'when AR accepts the delete' do
      it 'issues the delete under the npm literal, and returns nil', :aggregate_failures do
        request = stub_request(:delete, delete_url)
          .with(headers: { 'Authorization' => "Bearer #{token}" })
          .to_return(status: 202, body: '', headers: json_headers)

        expect(perform).to be_nil
        expect(request).to have_been_requested
      end

      it 'treats the empty body as the whole outcome rather than parsing a payload', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_dist_tag_delete(status: 202)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when a caller tries to choose the format segment' do
      it 'accepts no format argument, so the segment cannot be steered off npm' do
        expect do
          client.delete_npm_dist_tag(slug: slug, repository_name: name, tag_id: tag_id, format: 'maven')
        end.to raise_error(ArgumentError, /unknown keyword: :format/)
      end
    end

    # Hosted-only route: AR answers 404 on a remote repository permanently (S17), and this
    # maps it like any other 404 because the client takes no kind.
    context 'when the tag is already gone (404)' do
      it 'raises ApiError carrying the status rather than resolving nil', :aggregate_failures do
        stub_dist_tag_delete(status: 404, body: error_envelope(code: 'not_found').to_json)

        expect { perform }.to raise_error(described_class::ApiError) do |error|
          expect(error.status).to eq(404)
          expect(error.code).to eq('not_found')
        end
      end
    end

    context 'when AR refuses the write (401 and 403)' do
      where(:status) { [401, 403] }

      with_them do
        it 'raises AuthorizationError, not ApiError, and reports the auth failure once', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_dist_tag_delete(status: status, body: error_envelope(code: 'forbidden').to_json)

          expect { perform }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error).not_to be_a(described_class::ApiError)
          end
          expect_auth_failure_reported_once(status)
        end
      end
    end

    context 'when AR cannot answer the delete (500 and 503)' do
      where(:status) { [500, 503] }

      with_them do
        it 'raises UnavailableError and redacts an echoed credential in both errors', :aggregate_failures do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          echoed = "rejected: Authorization: Bearer #{jwt_credential}"
          stub_dist_tag_delete(status: status, body: error_envelope(message: echoed).to_json)

          expect { perform }.to raise_error(described_class::UnavailableError) do |error|
            expect(error.message).to include('Bearer [REDACTED]')
            expect(error.message).not_to include(jwt_credential)
          end
          expect(Gitlab::ErrorTracking).to have_received(:log_exception) do |logged, _context|
            expect(logged.message).not_to include(jwt_credential)
          end
        end
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it 'raises UnavailableError rather than reading another 2xx as acceptance' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_dist_tag_delete(status: 200, body: '{}')

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end

    context 'when a path segment is blank or a bare dot-segment' do
      where(:slug, :name, :tag_id) do
        ''         | 'my-repo' | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | ''        | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | '..'      | 'a1b2c3d4-0000-0000-0000-000000000000'
        'my-group' | 'my-repo' | nil
        'my-group' | 'my-repo' | ''
        'my-group' | 'my-repo' | '..'
      end

      with_them do
        it 'raises ArgumentError without contacting the token exchange or AR', :aggregate_failures do
          expect { perform }.to raise_error(ArgumentError)
          expect(token_exchange).not_to have_received(:token_for)
          expect(a_request(:any, %r{\A#{Regexp.escape(base_url)}})).not_to have_been_made
        end
      end

      context 'when the tag id is blank' do
        let(:tag_id) { '' }

        it 'names tag_id in the error' do
          expect { perform }.to raise_error(ArgumentError, 'tag_id is required')
        end
      end
    end

    context 'when the path segments contain path separators' do
      let(:slug) { 'grp/x' }
      let(:name) { 'evil/segment' }
      let(:tag_id) { 'a/b' }

      it 'percent-encodes every path segment so a value cannot smuggle extra segments', :aggregate_failures do
        encoded = stub_request(:delete, "#{base_url}/api/v1/grp%2Fx/repositories/evil%2Fsegment/npm/tags/a%2Fb")
          .to_return(status: 202, body: '', headers: json_headers)
        traversed = stub_request(:delete, "#{base_url}/api/v1/grp/x/repositories/evil/segment/npm/tags/a/b")

        perform

        expect(encoded).to have_been_requested
        expect(traversed).not_to have_been_requested
      end
    end

    context 'when handling the credential' do
      it 'attaches it as a Bearer header, never in the request URI', :aggregate_failures do
        stub_dist_tag_delete(status: 202)

        perform

        expect(token_exchange).to have_received(:token_for).with(current_user, nil)
        expect(a_request(:delete, delete_url).with { |req| req.uri.to_s.exclude?(token) }).to have_been_made
      end
    end

    context 'when a transport failure occurs on the DELETE' do
      before do
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
      end

      it 'does not retry and issues the DELETE exactly once', :aggregate_failures do
        stub_request(:delete, delete_url).to_timeout

        expect { perform }.to raise_error(described_class::UnavailableError)
        expect(a_request(:delete, delete_url)).to have_been_made.once
      end
    end
  end

  describe '#component_records' do
    let(:service_token) { 'ar-service-credential-value' }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: service_token) }
    let(:service_client) do
      described_class.new(base_url: base_url, token_exchange: token_exchange, service_credential: service_credential)
    end

    let(:component_records_url) { "#{base_url}/api/gitlab/v1/billing/component_records" }
    let(:since) { Date.new(2026, 8, 15) }
    let(:since_query) { { since: '2026-08-15' } }
    let(:records_cursor) { 'eyJzaW5jZSI6IjIwMjYtMDgtMTUiLCJkYXkiOjF9' }

    let(:record_response) do
      {
        'event_id' => '0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10',
        'event_type' => 'artifact_registry_component',
        'feature_qualified_name' => 'artifact_registry_component/v1',
        'unit_of_measure' => 'components',
        'quantity' => 412,
        'usage_at' => '2026-08-15T00:03:12Z',
        'period_start' => '2026-08-15T00:00:00Z',
        'namespace_id' => '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70',
        'billing_entity_type' => 'top_level_group',
        'billing_entity_id' => 2147483647
      }
    end

    let(:records_body) do
      other_record_response = record_response.merge(
        'event_id' => '7c1e2d3f-4a5b-5c6d-8e7f-9a0b1c2d3e4f',
        'quantity' => 3,
        'namespace_id' => '01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f71'
      )

      { records: [record_response, other_record_response] }
    end

    def stub_component_records(status: 200, body: records_body.to_json, headers: json_headers, query: since_query)
      stub_request(:get, component_records_url).with(query: query)
        .to_return(status: status, body: body, headers: headers)
    end

    def next_link(cursor)
      "<#{component_records_url}?since=2026-08-15&cursor=#{cursor}>; rel=\"next\""
    end

    it 'declares since as required and cursor and limit as optional keywords' do
      expect(described_class.instance_method(:component_records).parameters)
        .to eq([[:keyreq, :since], [:key, :cursor], [:key, :limit]])
    end

    context 'when the caller passes a since that is not a Date' do
      where(:since_value) do
        [
          Time.utc(2026, 8, 15),
          DateTime.new(2026, 8, 15),
          '2026-08-15'
        ]
      end

      with_them do
        it 'raises ArgumentError and sends no request', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(component_records_url)}})

          expect { service_client.component_records(since: since_value) }
            .to raise_error(ArgumentError, 'since must be a Date')
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when AR returns a page that carries rel="next"' do
      it 'parses the records and returns the next cursor from the Link header', :aggregate_failures do
        request = stub_component_records(headers: json_headers.merge('Link' => next_link(records_cursor)))

        page = service_client.component_records(since: since)

        expect(request).to have_been_requested.once
        expect(page.nodes).to all(be_a(ArtifactRegistry::ComponentRecord))
        expect(page.nodes.map(&:event_id))
          .to eq(%w[0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10 7c1e2d3f-4a5b-5c6d-8e7f-9a0b1c2d3e4f])
        expect(page.nodes.map(&:quantity)).to eq([412, 3])
        expect(page.next_cursor).to eq(records_cursor)
      end
    end

    context 'when AR returns the last page, which carries no rel="next"' do
      it 'parses the records and returns no next cursor', :aggregate_failures do
        stub_component_records

        page = service_client.component_records(since: since)

        expect(page.nodes.map(&:event_id))
          .to eq(%w[0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10 7c1e2d3f-4a5b-5c6d-8e7f-9a0b1c2d3e4f])
        expect(page.next_cursor).to be_nil
      end
    end

    context 'when the Link header names rel="next" but yields no cursor' do
      it 'raises UnavailableError rather than reading the page as the last one', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        link = %(<#{component_records_url}?since=2026-08-15>; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
        expect(logged.map { |error, _context| error.message }).to eq(
          ['Artifact Registry next link carries no cursor', 'Artifact Registry returned an unexpected success response']
        )
      end

      it 'raises UnavailableError when the next link carries a blank cursor', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        link = %(<#{component_records_url}?since=2026-08-15&cursor=>; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
        expect(logged.map { |error, _context| error.message }).to eq(
          ['Artifact Registry next link carries no cursor', 'Artifact Registry returned an unexpected success response']
        )
      end

      it 'raises UnavailableError when the next link carries a malformed URI', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_component_records(headers: json_headers.merge('Link' => '<https://ar/a b?cursor=x>; rel="next"'))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
        # The malformed entry is dropped, so the header yields no usable rel and is reported too.
        expect(logged.map { |error, _context| error.class })
          .to eq([URI::InvalidURIError, described_class::Error, described_class::UnavailableError])
      end
    end

    context 'when the Link header carries a malformed entry beside a valid next link' do
      it 'returns the next cursor and logs the malformed entry', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(#{next_link(records_cursor)}, <https://ar/a b>; rel="self")
        stub_component_records(headers: json_headers.merge('Link' => link))

        page = service_client.component_records(since: since)

        expect(page.next_cursor).to eq(records_cursor)
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(URI::InvalidURIError), hash_including(url: base_url)
        )
      end
    end

    context 'when the Link header carries a malformed entry before a next link without a cursor' do
      it 'raises UnavailableError and logs the malformed entry', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<https://ar/a b>; rel="prev", <#{component_records_url}?since=2026-08-15>; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
        expect(Gitlab::ErrorTracking).to have_received(:log_exception).with(
          instance_of(URI::InvalidURIError), hash_including(url: base_url)
        ).once
      end
    end

    context 'when a malformed entry follows a prev link whose other parameter holds rel="next"' do
      it 'reads the page as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; myrel="next"; rel="prev", <https://ar/a b>; rel="self")
        stub_component_records(headers: json_headers.merge('Link' => link))

        page = service_client.component_records(since: since)

        expect(page.next_cursor).to be_nil
      end
    end

    context 'when the Link header names no next relation' do
      it 'returns no next cursor for a relation the client does not read', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15&cursor=#{records_cursor}>; rel="nxt")
        stub_component_records(headers: json_headers.merge('Link' => link))

        page = service_client.component_records(since: since)

        expect(page.nodes.size).to eq(2)
        expect(page.next_cursor).to be_nil
      end
    end

    context 'when the Link header names a relation that only starts with next' do
      it 'reads the page as the last one', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        prev_link = %(<#{component_records_url}?cursor=#{records_cursor}>; rel="prev")
        next_archive_link = %(<#{component_records_url}?cursor=other>; rel="next-archive")
        stub_component_records(headers: json_headers.merge('Link' => "#{prev_link}, #{next_archive_link}"))

        page = service_client.component_records(since: since)

        expect(page.nodes.size).to eq(2)
        expect(page.next_cursor).to be_nil
      end
    end

    context 'when a next link without a cursor has no semicolon before rel' do
      it 'raises UnavailableError' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15> rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when the next relation is single-quoted and the link carries no cursor' do
      it 'raises UnavailableError' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; rel='next')
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when another link parameter mentions rel before the rel parameter' do
      it 'refuses a next link without a cursor' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; title="rel=self"; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end

      it 'reads a page whose only rel mention is inside a title as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; title="see rel=next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect(service_client.component_records(since: since).next_cursor).to be_nil
      end
    end

    context 'when another parameter value holds a semicolon before the rel parameter' do
      it 'refuses a next link without a cursor' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; title="a; rel=self"; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end

      it 'reads a prev-only page as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15&cursor=#{records_cursor}>; title="a; rel=next"; rel="prev")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect(service_client.component_records(since: since).next_cursor).to be_nil
      end
    end

    context 'when another parameter value holds a comma before the rel parameter' do
      it 'reads a prev-only page as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        url = "#{component_records_url}?since=2026-08-15&cursor=#{records_cursor}"
        link = %(<#{url}>; title="see, rel=next"; rel="prev")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect(service_client.component_records(since: since).next_cursor).to be_nil
      end
    end

    context 'when another parameter of a prev-only link holds rel="next"' do
      where(:link_params) { [%(myrel="next"; rel="prev"), %(title='see rel="next"'; rel="prev")] }

      with_them do
        it 'reads the page as the last one' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          link = %(<#{component_records_url}?since=2026-08-15>; #{link_params})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect(service_client.component_records(since: since).next_cursor).to be_nil
        end
      end
    end

    context 'when a prev-only link carries a cursor and another parameter holds rel="next"' do
      let(:cursored_prev_link) do
        %(<#{component_records_url}?since=2026-08-15&cursor=PREVCURSOR>; myrel="next"; rel="prev")
      end

      it 'reads the page as the last one and logs no next link without a cursor', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_component_records(headers: json_headers.merge('Link' => cursored_prev_link))

        page = service_client.component_records(since: since)

        expect(page.next_cursor).to be_nil
        expect(logged.map { |error, _context| error.message }).not_to include(
          'Artifact Registry next link carries no cursor'
        )
      end

      it 'raises UnavailableError when a next link without a cursor precedes the prev link' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?since=2026-08-15>; rel="next", #{cursored_prev_link})
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when an unquoted parameter value carries an unbalanced quote before a next link without a cursor' do
      let(:url) { "#{component_records_url}?since=2026-08-15" }

      before do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
      end

      it 'raises UnavailableError when the stray quote is double and the next relation double-quoted' do
        link = %(<#{url}>; title=5"; rel="prev", <#{url}>; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end

      it 'raises UnavailableError when the stray quote is single and the next relation single-quoted' do
        link = %(<#{url}>; title=O'Neil, <#{url}>; rel='next')
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when an unquoted parameter value carries a stray < before a next link without a cursor' do
      it 'raises UnavailableError' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        url = "#{component_records_url}?since=2026-08-15"
        link = %(<#{url}>; title=a<b; rel="prev", <#{url}>; rel='next')
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when a bare parameter value holds = and a quote before a single-quoted next link without a cursor' do
      let(:url) { "#{component_records_url}?since=2026-08-15" }

      before do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
      end

      where(:first_params, :next_params) do
        [
          [%(title=a="b; rel=prev), %(rel='next'; type="text/html")],
          [%(title=x='y; rel="prev"), %(rel='next'; t='z')]
        ]
      end

      with_them do
        it 'raises UnavailableError' do
          link = %(<#{url}>; #{first_params}, <#{url}>; #{next_params})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::UnavailableError)
        end
      end
    end

    context 'when a quoted value never closes before a next link without a cursor' do
      let(:url) { "#{component_records_url}?since=2026-08-15" }

      before do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
      end

      where(:first_params, :next_params) do
        [
          [%(title="5), %(rel="next")],
          [%(title='5), %(rel='next')],
          [%(title="5), %(rel=next; type="text/html")]
        ]
      end

      with_them do
        it 'raises UnavailableError' do
          link = %(<#{url}>; #{first_params}, <#{url}>; #{next_params})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::UnavailableError)
        end
      end
    end

    context 'when a quoted value never closes inside a next link with a cursor' do
      it 'raises UnavailableError rather than reading the page as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?cursor=C1>; title="5; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when a quoted value swallows the next relation and a later rel names another relation' do
      where(:link_params) do
        [
          %(title="5; rel="next"; rel="nofollow"),
          %(title="5; rel="next"; type=x; rel=prev)
        ]
      end

      with_them do
        it 'raises UnavailableError rather than reading the page as the last one' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          link = %(<#{component_records_url}?cursor=C1>; #{link_params})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::UnavailableError)
        end
      end
    end

    context 'when a prev entry precedes a next link whose rel cannot be read' do
      it 'raises UnavailableError rather than reading the page as the last one' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        prev_link = %(<#{component_records_url}?since=2026-08-15>; rel="prev")
        unreadable_next_link = %(<#{component_records_url}?cursor=C1>; title="5; rel="next")
        header = "#{prev_link}, #{unreadable_next_link}"
        stub_component_records(headers: json_headers.merge('Link' => header))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
      end
    end

    context 'when a quoted value holds a quoted pair before a next link with a cursor' do
      it 'returns the next cursor' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?cursor=C1>; title="a\\"b; rel=prev"; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect(service_client.component_records(since: since).next_cursor).to eq('C1')
      end
    end

    context 'when an unclosed quote hides the rel of a next link with a cursor and a later rel is readable' do
      where(:later_params) { [%(rel="nofollow"), %(type=x; rel=prev)] }

      with_them do
        it 'raises UnavailableError rather than reading the page as the last one' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          link = %(<#{component_records_url}?cursor=C1>; title="5; rel="next"; #{later_params})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::UnavailableError)
        end
      end
    end

    context 'when an unquoted parameter value carries an unbalanced quote before a next link with a cursor' do
      where(:stray_value) { %w[5" O'Neil] }

      with_them do
        it 'returns the next cursor' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          url = "#{component_records_url}?since=2026-08-15"
          link = %(<#{url}>; title=#{stray_value}; rel="prev", #{next_link(records_cursor)})
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect(service_client.component_records(since: since).next_cursor).to eq(records_cursor)
        end
      end
    end

    context 'when only one refusal check sees a next link without a cursor' do
      where(:link_template) do
        [
          '<%<url>s&a=1,2>; rel="next"',
          '<%<url>s>; title="a,b"; rel="next"',
          '<%<url>s>; title="5, x<%<url>s>; rel="next"',
          '<%<url>s>; title="5, <%<url>s&a=1,2>; rel="next"',
          %(<%<url>s>; title="5, x<%<url>s>; rel='next'; type="text/html")
        ]
      end

      with_them do
        it 'raises UnavailableError' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          link = format(link_template, url: "#{component_records_url}?since=2026-08-15")
          stub_component_records(headers: json_headers.merge('Link' => link))

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::UnavailableError)
        end
      end
    end

    context 'when the Link header names a rel inside the link URI' do
      it 'reads the page as the last one', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        link = %(<#{component_records_url}?a=1;rel=next>; rel="self")
        stub_component_records(headers: json_headers.merge('Link' => link))

        page = service_client.component_records(since: since)

        expect(page.nodes.size).to eq(2)
        expect(page.next_cursor).to be_nil
      end
    end

    context 'when a Link entry names no relation' do
      it 'reads the entry as naming no relation of its own', :aggregate_failures do
        entry = %(<#{component_records_url}?since=2026-08-15>; title="a")
        params = entry.sub(/\A\s*<[^>]*>/, '')

        expect(service_client.send(:rel_inside_quoted_value?, entry, params)).to be(false)
        expect(service_client.send(:rel_cut_by_quote?, entry, params)).to be(false)
      end
    end

    context 'when the only Link entry carries no rel parameter' do
      it 'reads the page as the last one', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        link = %(<#{component_records_url}?since=2026-08-15&cursor=#{records_cursor}>; foo="bar")
        stub_component_records(headers: json_headers.merge('Link' => link))

        page = service_client.component_records(since: since)

        expect(page.nodes.size).to eq(2)
        expect(page.next_cursor).to be_nil
        expect(logged.map { |error, _context| error.message }).to eq(
          ['Artifact Registry Link header yielded no usable rels']
        )
      end
    end

    context 'when a Link entry with no rel parameter precedes a next link without a cursor' do
      it 'raises UnavailableError', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        link = %(<#{component_records_url}?page=2>, <#{component_records_url}?since=2026-08-15>; rel="next")
        stub_component_records(headers: json_headers.merge('Link' => link))

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::UnavailableError)
        expect(logged.map { |error, _context| error.message }).to eq(
          ['Artifact Registry next link carries no cursor', 'Artifact Registry returned an unexpected success response']
        )
      end
    end

    context 'when AR returns a page with no records' do
      it 'returns an empty page with no next cursor', :aggregate_failures do
        stub_component_records(body: { records: [] }.to_json)

        page = service_client.component_records(since: since)

        expect(page.nodes).to be_empty
        expect(page.next_cursor).to be_nil
      end
    end

    context 'with the cursor and limit' do
      it 'forwards since, the cursor verbatim, and the limit as query parameters', :aggregate_failures do
        request = stub_component_records(query: since_query.merge(cursor: records_cursor, limit: '2'))

        page = service_client.component_records(since: since, cursor: records_cursor, limit: 2)

        expect(request).to have_been_requested.once
        expect(page.nodes.size).to eq(2)
      end
    end

    context 'when handling the credential' do
      it 'sends the service token and no Authorization header, and never consults the token exchange',
        :aggregate_failures do
        stub_component_records

        service_client.component_records(since: since)

        expect(
          a_request(:get, component_records_url).with(
            query: since_query,
            headers: { ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER => service_token }
          )
        ).to have_been_made.once
        expect(
          a_request(:get, component_records_url).with(query: since_query) { |req| req.headers.key?('Authorization') }
        ).not_to have_been_made
        expect(token_exchange).not_to have_received(:token_for)
      end

      context 'when the service credential is unconfigured' do
        let(:service_credential) { ArtifactRegistry::ServiceCredential.new }

        it 'raises AuthorizationError and issues no request', :aggregate_failures do
          request = stub_request(:get, %r{#{Regexp.escape(component_records_url)}})

          expect { service_client.component_records(since: since) }
            .to raise_error(described_class::AuthorizationError)
          expect(request).not_to have_been_requested
        end
      end
    end

    context 'when a record carries a field the client does not know' do
      let(:records_body) { { records: [record_response.merge('newly_added_ar_field' => 'ignored')] } }

      it 'ignores the field and still exposes every documented field', :aggregate_failures do
        stub_component_records

        record = service_client.component_records(since: since).nodes.sole

        expect(record.event_id).to eq('0b6f9c4e-6a52-5c38-9f7e-2d8c1f4a7b10')
        expect(record.event_type).to eq('artifact_registry_component')
        expect(record.feature_qualified_name).to eq('artifact_registry_component/v1')
        expect(record.unit_of_measure).to eq('components')
        expect(record.quantity).to eq(412)
        expect(record.usage_at).to eq(DateTime.iso8601('2026-08-15T00:03:12Z'))
        expect(record.period_start).to eq(DateTime.iso8601('2026-08-15T00:00:00Z'))
        expect(record.namespace_id).to eq('01923b6e-7f2c-7d41-9a3e-5b1c2d4e6f70')
        expect(record.billing_entity_type).to eq('top_level_group')
        expect(record.billing_entity_id).to eq(2147483647)
        expect(record).not_to respond_to(:newly_added_ar_field)
      end
    end

    context 'when AR answers 400' do
      it 'raises ApiError carrying the envelope code and message, without a report', :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_component_records(
          status: 400,
          body: error_envelope(code: 'bad_request', message: 'cursor was issued for another since').to_json
        )

        expect { service_client.component_records(since: since) }.to raise_error(described_class::ApiError) do |e|
          expect(e.status).to eq(400)
          expect(e.code).to eq('bad_request')
          expect(e.message).to eq('cursor was issued for another since')
        end
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when AR answers 401' do
      it 'raises AuthorizationError, reported once, without the credential in the report', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_component_records(status: 401, body: error_envelope(code: 'unauthorized', request_id: 'req-401').to_json)

        expect { service_client.component_records(since: since) }
          .to raise_error(described_class::AuthorizationError) { |e| expect(e.request_id).to eq('req-401') }
        expect_auth_failure_reported_once(401)
        expect(logged.to_s).not_to include(service_token)
      end
    end

    # The usage job stops its run on this 404 and must tell it apart from an
    # outage, so it raises rather than resolving nil like the repository reads.
    context 'when AR answers 404' do
      it 'raises ApiError carrying the envelope code and message, not UnavailableError, without a report',
        :aggregate_failures do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_component_records(status: 404, body: error_envelope(code: 'not_found', message: 'not found').to_json)

        expect { service_client.component_records(since: since) }.to raise_error(described_class::ApiError) do |e|
          expect(e).not_to be_a(described_class::UnavailableError)
          expect(e.status).to eq(404)
          expect(e.code).to eq('not_found')
          expect(e.message).to eq('not found')
        end
        expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
      end
    end

    context 'when AR answers 500' do
      it 'raises UnavailableError without retrying, reported once', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        request = stub_component_records(status: 500, body: error_envelope(code: 'internal_server_error').to_json)

        expect { service_client.component_records(since: since) }.to raise_error(described_class::UnavailableError)
        expect(request).to have_been_requested.once
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .once.with(instance_of(described_class::UnavailableError), hash_including(status: 500))
        expect(logged.to_s).not_to include(service_token)
      end
    end

    context 'when AR answers another status from the shared taxonomy' do
      where(:status, :code, :error_class) do
        403 | 'forbidden'           | ArtifactRegistry::Errors::AuthorizationError
        429 | 'too_many_requests'   | ArtifactRegistry::Errors::UnavailableError
        503 | 'service_unavailable' | ArtifactRegistry::Errors::UnavailableError
        422 | 'unprocessable'       | ArtifactRegistry::Errors::ApiError
      end

      with_them do
        it 'raises the mapped error carrying the status' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_component_records(status: status, body: error_envelope(code: code).to_json)

          expect { service_client.component_records(since: since) }
            .to raise_error(error_class) { |e| expect(e.status).to eq(status) }
        end
      end
    end

    context 'when an error status carries an unreadable body' do
      where(:status, :error_class) do
        400 | ArtifactRegistry::Errors::ApiError
        500 | ArtifactRegistry::Errors::UnavailableError
      end

      with_them do
        it 'raises the mapped error carrying the status' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_component_records(status: status, body: '{not json')

          expect { service_client.component_records(since: since) }
            .to raise_error(error_class) { |e| expect(e.status).to eq(status) }
        end
      end
    end

    context 'when a transport failure occurs on the GET' do
      it 'retries the GET once and then raises UnavailableError', :aggregate_failures do
        logged = []
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
        stub_request(:get, component_records_url).with(query: since_query).to_timeout

        expect { service_client.component_records(since: since) }.to raise_error(described_class::UnavailableError)
        expect(a_request(:get, component_records_url).with(query: since_query)).to have_been_made.twice
        expect(logged.to_s).not_to include(service_token)
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      where(:body) do
        [
          '',
          '{}',
          '[]',
          '{"records": {}}',
          '{"records": ["not-an-object"]}'
        ]
      end

      with_them do
        it 'raises UnavailableError rather than reading it as a page' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_component_records(body: body)

          expect { service_client.component_records(since: since) }.to raise_error(described_class::UnavailableError)
        end
      end
    end
  end

  describe 'AR-supplied values in reports' do
    let(:uuid) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:namespace_url) { "#{base_url}/api/gitlab/v1/namespaces/#{uuid}" }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'svc') }
    let(:service_client) { described_class.new(base_url: base_url, service_credential: service_credential) }

    it 'keeps the namespace uuid on a terminal failure, not only on the 404', :aggregate_failures do
      logged = []
      allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
      stub_request(:get, namespace_url).to_return(status: 503, body: '{}', headers: json_headers)

      expect { service_client.namespace(uuid: uuid) }.to raise_error(described_class::UnavailableError)
      expect(logged.last.last).to include(uuid: uuid)
    end

    context 'when a transport failure is reported per attempt' do
      let(:logged) { [] }
      let(:reported_urls) { logged.map { |_exception, context| context[:url] } }

      before do
        allow(Gitlab::ErrorTracking).to receive(:log_exception) { |*args| logged << args }
        stub_const('ArtifactRegistry::Transport::RETRY_OPTIONS', retry_options)
        stub_request(:get, repository_url).to_raise(Faraday::ConnectionFailed)
      end

      it 'keeps the adapter backtrace' do
        expect { client.repository(slug: slug, name: name) }.to raise_error(described_class::UnavailableError)
        expect(logged.first.first.backtrace).to be_present
      end

      context 'when the base URL ends in a slash' do
        subject(:trailing_client) do
          described_class.new(base_url: "#{base_url}/", current_user: current_user,
            token_exchange: token_exchange)
        end

        it 'does not double the separator in the reported URL' do
          expect { trailing_client.repository(slug: slug, name: name) }
            .to raise_error(described_class::UnavailableError)
          expect(reported_urls).to all(exclude('//api'))
        end
      end
    end
  end

  describe 'credential path isolation (one-client checkpoint)' do
    let(:uuid) { 'a1b2c3d4-0000-0000-0000-000000000000' }
    let(:namespace_url) { "#{base_url}/api/gitlab/v1/namespaces/#{uuid}" }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'svc') }
    # Permissive: would mint a token even for a nil user, so the guard (not the
    # exchange returning nil) must be the boundary.
    let(:permissive_exchange) { instance_double(ArtifactRegistry::TokenExchange, token_for: 'per-user-token') }

    it 'rejects a per-user method on a service-only instance before token_for runs', :aggregate_failures do
      request = stub_request(:get, repository_url)
      service_only = described_class.new(
        base_url: base_url, service_credential: service_credential, token_exchange: permissive_exchange
      )

      expect { service_only.repository(slug: slug, name: name) }
        .to raise_error(ArgumentError, /current_user is required/)
      expect(permissive_exchange).not_to have_received(:token_for)
      expect(request).not_to have_been_requested
    end

    it 'never consults the service credential from a per-user method', :aggregate_failures do
      stub_ar_get(status: 200, body: repository_response.to_json)

      described_class.new(base_url: base_url, current_user: current_user,
        token_exchange: token_exchange, service_credential: service_credential).repository(slug: slug, name: name)

      expect(service_credential).not_to have_received(:token)
    end

    it 'sends the per-user token as a bearer and no service-token header on a per-user method',
      :aggregate_failures do
      stub_ar_get(status: 200, body: repository_response.to_json)

      described_class.new(base_url: base_url, current_user: current_user,
        token_exchange: token_exchange, service_credential: service_credential).repository(slug: slug, name: name)

      expect(a_request(:get, repository_url).with(headers: { 'Authorization' => "Bearer #{token}" }))
        .to have_been_made
      expect(
        a_request(:get, repository_url)
          .with { |req| req.headers.key?(ArtifactRegistry::Transport::SERVICE_TOKEN_HEADER) }
      ).not_to have_been_made
    end

    it 'fails closed on a service method when no service credential is passed', :aggregate_failures do
      request = stub_request(:get, namespace_url)
      null_client = described_class.new(base_url: base_url)

      expect { null_client.namespace(uuid: uuid) }.to raise_error(described_class::AuthorizationError)
      expect(request).not_to have_been_requested
    end

    # The blank guard is authed_request's, on the composed path: a credential
    # that is empty or whitespace-only must fail closed and issue no request,
    # so a future narrowing of the guard to token.nil? is caught here.
    context 'when the resolved credential is blank or whitespace-only' do
      where(:credential_value) { ['', '   '] }

      with_them do
        it 'the service path fails closed and makes no request', :aggregate_failures do
          blank_credential = instance_double(ArtifactRegistry::ServiceCredential, token: credential_value)
          client = described_class.new(base_url: base_url, service_credential: blank_credential)

          expect { client.namespace(uuid: uuid) }.to raise_error(described_class::AuthorizationError)
          expect(a_request(:get, namespace_url)).not_to have_been_made
        end

        it 'the per-user path fails closed and makes no request', :aggregate_failures do
          blank_exchange = instance_double(ArtifactRegistry::TokenExchange, token_for: credential_value)
          client = described_class.new(base_url: base_url, current_user: current_user, token_exchange: blank_exchange)

          expect { client.repository(slug: slug, name: name) }.to raise_error(described_class::AuthorizationError)
          expect(a_request(:get, repository_url)).not_to have_been_made
        end
      end
    end

    # A credential that raises AuthorizationError (unreadable or charset-invalid
    # mount) must surface as a Client::Error the caller can rescue, and must not
    # crash the reporter's fallback branch on the way out.
    context 'when the resolved credential raises AuthorizationError' do
      let(:raising_credential) do
        instance_double(ArtifactRegistry::ServiceCredential).tap do |cred|
          allow(cred).to receive(:token).and_raise(described_class::AuthorizationError, 'service token unreadable')
        end
      end

      it 'surfaces AuthorizationError as a Client::Error and makes no request', :aggregate_failures do
        client = described_class.new(base_url: base_url, service_credential: raising_credential)

        expect { client.namespace(uuid: uuid) }.to raise_error(described_class::Error)
        expect(a_request(:get, namespace_url)).not_to have_been_made
      end
    end
  end

  describe 'origin validation' do
    context 'in production' do
      let(:plaintext_url) { 'http://ar.test' }

      before do
        allow(Rails.env).to receive(:production?).and_return(true)
      end

      it 'still constructs with a plaintext base URL, since the guard is at request time' do
        expect { described_class.new(base_url: plaintext_url, current_user: current_user) }
          .not_to raise_error
      end

      it 'refuses http on the per-user path before the token is minted', :aggregate_failures do
        request = stub_request(:post, %r{/connection_test})
        client = described_class.new(
          base_url: plaintext_url, current_user: current_user, token_exchange: token_exchange)

        expect { client.test_namespace_upstream_connection(slug: 'grp', format: 'maven', url: 'https://up.test') }
          .to raise_error(described_class::ConfigurationError, /HTTPS in production/)
        expect(request).not_to have_been_requested
        expect(token_exchange).not_to have_received(:token_for)
      end
    end

    it 'raises ConfigurationError, not a raw parser error, on a malformed URL', :aggregate_failures do
      ['http://[::1%25eth0]:8080', 'http://exa mple.test', ':::'].each do |url|
        expect { described_class.new(base_url: url) }.to raise_error(described_class::ConfigurationError)
      end
    end

    it 'does not mint or send a credential when the base URL is invalid', :aggregate_failures do
      expect { described_class.new(base_url: 'https://u:p@ar.test', token_exchange: token_exchange) }
        .to raise_error(described_class::ConfigurationError)
      expect(token_exchange).not_to have_received(:token_for)
    end
  end

  describe 'correlation id resolution' do
    let(:namespace_url) { "#{base_url}/api/gitlab/v1/namespaces/uuid-1" }
    let(:service_credential) { instance_double(ArtifactRegistry::ServiceCredential, token: 'svc') }

    it 'resolves the current correlation id per request, not at construction', :aggregate_failures do
      client = described_class.new(base_url: base_url, service_credential: service_credential)

      Labkit::Correlation::CorrelationId.use_id('corr-1') do
        request = stub_request(:get, namespace_url)
          .with(headers: { 'X-Request-Id' => 'corr-1' })
          .to_return(status: 200, body: { id: 'uuid-1' }.to_json, headers: json_headers)
        client.namespace(uuid: 'uuid-1')
        expect(request).to have_been_requested
      end
    end
  end

  def stub_ar_get(status:, body: '')
    stub_request(:get, repository_url).to_return(status: status, body: body, headers: json_headers)
  end

  def stub_ar_patch(status:, body: '')
    stub_request(:patch, repository_url).to_return(status: status, body: body, headers: json_headers)
  end

  def stub_ar_delete(status:, body: '')
    stub_request(:delete, repository_url)
      .with(query: { destructive: 'true' })
      .to_return(status: status, body: body, headers: json_headers)
  end

  def stub_ar_list(body:, headers: json_headers)
    stub_request(:get, request_url).to_return(status: 200, body: body, headers: headers)
  end

  def expect_auth_failure_reported_once(status)
    expect(Gitlab::ErrorTracking).to have_received(:log_exception).once
    expect(Gitlab::ErrorTracking).to have_received(:log_exception)
      .with(instance_of(described_class::AuthorizationError), hash_including(status: status))
  end

  def error_envelope(code: 'error_code', message: 'something went wrong', request_id: 'req-envelope-id')
    { error: { code: code, message: message, request_id: request_id } }
  end

  def repository_permissions
    ArtifactRegistry::Permissions::Verdicts::REPOSITORY_ACTIONS.index_with(true).merge('delete_repository' => false)
  end

  def namespace_permissions
    ArtifactRegistry::Permissions::Verdicts::NAMESPACE_ACTIONS.index_with(true).merge('delete_repository' => false)
  end
end
