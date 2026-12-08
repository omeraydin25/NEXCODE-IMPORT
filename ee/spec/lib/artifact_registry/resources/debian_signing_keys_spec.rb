# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::Resources::DebianSigningKeys, :aggregate_failures, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  include_context 'with an Artifact Registry resource'

  let(:keys_url) { "#{base_url}/api/v1/#{slug}/debian/signing_keys" }
  let(:key_id) { '0190a8a8-0000-7000-8000-000000000001' }
  let(:key_url) { "#{keys_url}/#{key_id}" }

  let(:key_response) do
    {
      'id' => key_id,
      'name' => 'release-2026',
      'algorithm' => 'rsa3072',
      'fingerprint' => 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678',
      'public_key' => "-----BEGIN PGP PUBLIC KEY BLOCK-----\n...\n-----END PGP PUBLIC KEY BLOCK-----\n",
      'default' => true,
      'origin' => 'generated',
      'repositories_count' => 2,
      'created_at' => '2026-11-30T10:00:00Z',
      'created_by' => '42'
    }
  end

  shared_examples 'a malformed key body' do |status:|
    where(:field, :value) do
      'id'                 | nil
      'name'               | ''
      'algorithm'          | nil
      'algorithm'          | 'ed25519'
      'fingerprint'        | nil
      'public_key'         | nil
      'public_key'         | ''
      'default'            | nil
      'default'            | 'true'
      'repositories_count' | nil
      'repositories_count' | '2'
      'repositories_count' | -1
    end

    with_them do
      it 'raises UnavailableError rather than returning a key the GraphQL type cannot render' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(http_method, request_url)
          .to_return(status: status, body: key_response.merge(field => value).to_json, headers: json_headers)

        expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
      end
    end
  end

  shared_examples 'a read AR refuses' do
    context 'when AR refuses the read (401 and 403)' do
      where(:status) { [401, 403] }

      with_them do
        it 'raises AuthorizationError, not ApiError or nil, and reports the auth failure once' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_request(http_method, request_url)
            .to_return(status: status, body: error_envelope(code: 'forbidden').to_json, headers: json_headers)

          expect { perform }.to raise_error(described_class::AuthorizationError) do |error|
            expect(error.status).to eq(status)
            expect(error).not_to be_a(described_class::ApiError)
          end
          expect_auth_failure_reported_once(status)
        end
      end
    end

    context 'when no credential is obtained' do
      let(:token_exchange) { instance_double(ArtifactRegistry::TokenExchange, token_for: nil) }

      it 'raises AuthorizationError and issues no request' do
        request = stub_request(http_method, request_url)

        expect { perform }
          .to raise_error(described_class::AuthorizationError, 'No Artifact Registry credential was obtained')
        expect(request).not_to have_been_requested
      end
    end
  end

  describe '#debian_signing_keys' do
    let(:http_method) { :get }
    let(:request_url) { keys_url }

    def perform(**arguments)
      client.debian_signing_keys(slug: slug, **arguments)
    end

    def stub_list(body: { signing_keys: [key_response] }.to_json, headers: json_headers, query: nil)
      request = stub_request(:get, keys_url)
      request = request.with(query: query) if query
      request.to_return(status: 200, body: body, headers: headers)
    end

    it 'reads the namespace debian key route with the Bearer credential and returns a page of keys' do
      request = stub_request(:get, keys_url)
        .with(headers: { 'Authorization' => "Bearer #{token}" })
        .to_return(status: 200, body: { signing_keys: [key_response] }.to_json, headers: json_headers)

      page = perform
      key = page.nodes.sole

      expect(request).to have_been_requested
      expect(key).to be_a(ArtifactRegistry::SigningKey)
      expect(key).to have_attributes(id: key_id, name: 'release-2026', algorithm: 'rsa3072',
        fingerprint: 'A1B2C3D4E5F60718293A4B5C6D7E8F9012345678', public_key: key_response['public_key'], default: true,
        repositories_count: 2)
      expect(key.created_at).to eq(DateTime.iso8601('2026-11-30T10:00:00Z'))
    end

    it 'accepts a key with no repositories' do
      stub_list(body: { signing_keys: [key_response.merge('repositories_count' => 0)] }.to_json)

      expect(perform.nodes.sole).to have_attributes(repositories_count: 0)
    end

    it 'forwards limit and cursor, and reads both cursors from the Link header' do
      link = %(<#{keys_url}?cursor=nxt>; rel="next", <#{keys_url}?cursor=prv>; rel="prev")
      stub_list(query: { limit: '5', cursor: 'abc' }, headers: json_headers.merge('Link' => link))

      page = perform(limit: 5, cursor: 'abc')

      expect(page.next_cursor).to eq('nxt')
      expect(page.prev_cursor).to eq('prv')
    end

    it_behaves_like 'a read AR refuses'

    it 'sends no query when neither limit nor cursor is given' do
      request = stub_list(query: {})

      perform

      expect(request).to have_been_requested
    end

    it 'returns an empty page for a namespace with no keys' do
      stub_list(body: { signing_keys: [] }.to_json)

      expect(perform.nodes).to be_empty
    end

    context 'when AR returns 404' do
      it 'returns nil and logs the miss, because the slug came from a resolved mapping' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:get, keys_url)
          .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

        expect(perform).to be_nil
        expect(Gitlab::ErrorTracking).to have_received(:log_exception)
          .with(instance_of(described_class::ApiError), hash_including(slug: slug, status: 404))
      end
    end

    context 'when AR returns a success response the contract does not allow' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '[]', body_class: 'Array'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}', body_class: 'Hash',
        list_class: 'NilClass', label: 'no signing_keys'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"signing_keys":{}}',
        body_class: 'Hash', list_class: 'Hash', label: 'signing_keys that is not an array'
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{"signing_keys":["x"]}',
        body_class: 'Hash', list_class: 'Array', label: 'a row that is not an object'
    end

    context 'when a row is malformed' do
      where(:field, :value) do
        'id'                 | nil
        'public_key'         | nil
        'algorithm'          | 'ed25519'
        'default'            | nil
        'repositories_count' | nil
        'repositories_count' | -1
      end

      with_them do
        it 'raises UnavailableError for the whole page and reports list_class Array' do
          allow(Gitlab::ErrorTracking).to receive(:log_exception)
          stub_list(body: { signing_keys: [key_response, key_response.merge(field => value)] }.to_json)

          expect { perform }.to raise_error(described_class::UnavailableError, /unexpected success response/)
          expect(Gitlab::ErrorTracking).to have_received(:log_exception)
            .with(instance_of(described_class::UnavailableError),
              hash_including(body_class: 'Hash', list_class: 'Array'))
        end
      end
    end

    context 'when the slug is blank or a bare dot-segment' do
      where(:bad_slug) { ['', '..'] }

      with_them do
        it 'raises ArgumentError before any request' do
          request = stub_list

          expect { client.debian_signing_keys(slug: bad_slug) }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
        end
      end
    end
  end

  describe '#debian_signing_key' do
    let(:http_method) { :get }
    let(:request_url) { key_url }

    def perform
      client.debian_signing_key(slug: slug, id: key_id)
    end

    it 'reads the key member route and returns the key' do
      stub_request(:get, key_url).to_return(status: 200, body: key_response.to_json, headers: json_headers)

      expect(perform).to have_attributes(id: key_id, default: true)
    end

    it 'accepts a key with no repositories' do
      stub_request(:get, key_url)
        .to_return(status: 200, body: key_response.merge('repositories_count' => 0).to_json, headers: json_headers)

      expect(perform).to have_attributes(id: key_id, repositories_count: 0)
    end

    it_behaves_like 'a read AR refuses'

    it 'returns nil on a 404 without logging, as for any deep link' do
      allow(Gitlab::ErrorTracking).to receive(:log_exception)
      stub_request(:get, key_url)
        .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

      expect(perform).to be_nil
      expect(Gitlab::ErrorTracking).not_to have_received(:log_exception)
    end

    context 'when the id is malformed' do
      where(:bad_id) { ['', '..', 'a' * 257] }

      with_them do
        it 'returns nil before any request' do
          request = stub_request(:get, /#{Regexp.escape(keys_url)}/)

          expect(client.debian_signing_key(slug: slug, id: bad_id)).to be_nil
          expect(request).not_to have_been_requested
        end
      end
    end

    it 'percent-encodes the id so it cannot add a path segment' do
      encoded = stub_request(:get, "#{keys_url}/a%2Fb").to_return(status: 404, body: '')

      expect(client.debian_signing_key(slug: slug, id: 'a/b')).to be_nil
      expect(encoded).to have_been_requested
    end

    it_behaves_like 'a malformed key body', status: 200
  end
end
