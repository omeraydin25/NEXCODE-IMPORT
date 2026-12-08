# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::Resources::RpmSigningKeys, :aggregate_failures, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  include_context 'with an Artifact Registry resource'

  let(:keys_url) { "#{base_url}/api/v1/#{slug}/rpm/signing_keys" }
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
      'repositories_count' | -1
      'repositories_count' | '2'
      'repositories_count' | 1.5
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

  describe '#rpm_signing_keys' do
    let(:http_method) { :get }
    let(:request_url) { keys_url }

    def perform(**arguments)
      client.rpm_signing_keys(slug: slug, **arguments)
    end

    def stub_list(body: { signing_keys: [key_response] }.to_json, headers: json_headers, query: nil)
      request = stub_request(:get, keys_url)
      request = request.with(query: query) if query
      request.to_return(status: 200, body: body, headers: headers)
    end

    it 'reads the namespace rpm key route with the Bearer credential and returns a page of keys' do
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

          expect { client.rpm_signing_keys(slug: bad_slug) }.to raise_error(ArgumentError)
          expect(request).not_to have_been_requested
        end
      end
    end
  end

  describe '#rpm_signing_key' do
    let(:http_method) { :get }
    let(:request_url) { key_url }

    def perform
      client.rpm_signing_key(slug: slug, id: key_id)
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

          expect(client.rpm_signing_key(slug: slug, id: bad_id)).to be_nil
          expect(request).not_to have_been_requested
        end
      end
    end

    it 'percent-encodes the id so it cannot add a path segment' do
      encoded = stub_request(:get, "#{keys_url}/a%2Fb").to_return(status: 404, body: '')

      expect(client.rpm_signing_key(slug: slug, id: 'a/b')).to be_nil
      expect(encoded).to have_been_requested
    end

    it_behaves_like 'a malformed key body', status: 200
  end

  describe '#create_rpm_signing_key' do
    let(:http_method) { :post }
    let(:request_url) { keys_url }

    def perform(algorithm: nil)
      client.create_rpm_signing_key(slug: slug, name: 'release-2026', algorithm: algorithm)
    end

    it 'posts the name alone when no algorithm is given and returns the created key' do
      request = stub_request(:post, keys_url)
        .with(body: { name: 'release-2026' }.to_json)
        .to_return(status: 201, body: key_response.to_json, headers: json_headers)

      expect(perform).to have_attributes(id: key_id, name: 'release-2026')
      expect(request).to have_been_requested
    end

    it 'sends the algorithm when given' do
      request = stub_request(:post, keys_url)
        .with(body: { name: 'release-2026', algorithm: 'rsa4096' }.to_json)
        .to_return(status: 201, body: key_response.merge('algorithm' => 'rsa4096').to_json, headers: json_headers)

      expect(perform(algorithm: 'rsa4096').algorithm).to eq('rsa4096')
      expect(request).to have_been_requested
    end

    it 'refuses an algorithm AR does not accept, before any request' do
      request = stub_request(:post, keys_url)

      expect { perform(algorithm: 'ed25519') }.to raise_error(ArgumentError, /rsa3072, rsa4096/)
      expect(request).not_to have_been_requested
    end

    it 'refuses a blank name before any request' do
      request = stub_request(:post, keys_url)

      expect { client.create_rpm_signing_key(slug: slug, name: '') }.to raise_error(ArgumentError, /name/)
      expect(request).not_to have_been_requested
    end

    context 'when AR refuses the key' do
      where(:status, :code) do
        409 | 'name_taken'
        422 | 'limit_exceeded'
      end

      with_them do
        it 'raises ApiError carrying the code and the message' do
          stub_request(:post, keys_url).to_return(
            status: status, body: error_envelope(code: code, message: 'refused').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(described_class::ApiError, 'refused') do |error|
            expect(error.status).to eq(status)
            expect(error.code).to eq(code)
          end
        end
      end
    end

    context 'when every key-generation slot is busy' do
      it 'raises UnavailableError carrying the Retry-After seconds' do
        allow(Gitlab::ErrorTracking).to receive(:log_exception)
        stub_request(:post, keys_url).to_return(
          status: 503, body: error_envelope(code: 'service_unavailable').to_json,
          headers: json_headers.merge('Retry-After' => '1')
        )

        expect { perform }.to raise_error(described_class::UnavailableError) do |error|
          expect(error.status).to eq(503)
          expect(error.retry_after).to eq(1)
        end
      end
    end

    context 'when AR answers a 2xx other than 201' do
      it_behaves_like 'rejecting an unexpected success body', status: 200,
        body: -> { key_response.to_json }, body_class: 'Hash'
    end

    it_behaves_like 'a malformed key body', status: 201
  end

  describe '#set_default_rpm_signing_key' do
    let(:http_method) { :patch }
    let(:request_url) { key_url }

    def perform
      client.set_default_rpm_signing_key(slug: slug, id: key_id)
    end

    it 'patches default: true on the key member route and returns the key' do
      request = stub_request(:patch, key_url)
        .with(body: { default: true }.to_json)
        .to_return(status: 200, body: key_response.to_json, headers: json_headers)

      expect(perform).to have_attributes(id: key_id, default: true)
      expect(request).to have_been_requested
    end

    it 'raises ApiError for a key AR does not have' do
      stub_request(:patch, key_url)
        .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

      expect { perform }.to raise_error(described_class::ApiError) { |error| expect(error.status).to eq(404) }
    end

    it 'refuses a blank id before any request' do
      request = stub_request(:patch, /#{Regexp.escape(keys_url)}/)

      expect { client.set_default_rpm_signing_key(slug: slug, id: '') }.to raise_error(ArgumentError, /id/)
      expect(request).not_to have_been_requested
    end

    context 'when AR answers a 2xx other than 200' do
      it_behaves_like 'rejecting an unexpected success body', status: 201,
        body: -> { key_response.to_json }, body_class: 'Hash'
    end

    it_behaves_like 'a malformed key body', status: 200
  end

  describe '#delete_rpm_signing_key' do
    let(:http_method) { :delete }
    let(:request_url) { key_url }

    def perform
      client.delete_rpm_signing_key(slug: slug, id: key_id)
    end

    it 'deletes the key member route and returns true on 204' do
      request = stub_request(:delete, key_url).to_return(status: 204, body: '')

      expect(perform).to be(true)
      expect(request).to have_been_requested
    end

    it 'returns false when AR has no such key' do
      stub_request(:delete, key_url)
        .to_return(status: 404, body: error_envelope(code: 'not_found').to_json, headers: json_headers)

      expect(perform).to be(false)
    end

    it 'raises ApiError for a 404 with no error envelope' do
      stub_request(:delete, key_url).to_return(status: 404, body: '')

      expect { perform }.to raise_error(described_class::ApiError) { |error| expect(error.code).to be_nil }
    end

    context 'when AR refuses the delete' do
      where(:code) { %w[signing_key_in_use signing_key_default] }

      with_them do
        it 'raises ApiError carrying the 409 code' do
          stub_request(:delete, key_url).to_return(
            status: 409, body: error_envelope(code: code, message: 'refused').to_json, headers: json_headers
          )

          expect { perform }.to raise_error(described_class::ApiError, 'refused') do |error|
            expect(error.status).to eq(409)
            expect(error.code).to eq(code)
          end
        end
      end
    end

    context 'when AR answers a 2xx other than 204' do
      it_behaves_like 'rejecting an unexpected success body', status: 200, body: '{}', body_class: 'Hash'
      it_behaves_like 'rejecting an unexpected success body', status: 202, body: '', body_class: 'NilClass'
    end

    it 'refuses a blank id before any request' do
      request = stub_request(:delete, /#{Regexp.escape(keys_url)}/)

      expect { client.delete_rpm_signing_key(slug: slug, id: '') }.to raise_error(ArgumentError, /id/)
      expect(request).not_to have_been_requested
    end
  end
end
