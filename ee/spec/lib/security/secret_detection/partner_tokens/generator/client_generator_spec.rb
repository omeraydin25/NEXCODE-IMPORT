# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::SecretDetection::PartnerTokens::Generator::ClientGenerator, feature_category: :secret_detection do
  let(:vendor_definition) do
    Security::SecretDetection::PartnerTokens::Generator::VendorDefinition.new(
      token_type: 'Acme API token',
      class_name: 'AcmeGeneratedClient',
      partner_name: 'acme',
      endpoint: 'https://api.acme.dev/v1/whoami',
      http_method: 'get',
      auth_style: 'bearer',
      token_pattern: '\\Aacme_[a-z0-9]{20}\\z',
      sample_token: "acme_#{'a' * 20}",
      status_map: { '200' => 'active', '401' => 'inactive', '429' => 'rate_limit', '500' => 'network_error' },
      rate_limit_key: 'partner_acme_api',
      doc_url: 'https://docs.acme.example'
    )
  end

  let(:generator) { described_class.new(vendor_definition) }
  let(:regional_hosts) { ['https://api.acme.dev/v1/whoami', 'https://api.eu.acme.dev/v1/whoami'] }
  let(:prefix_attrs) { { auth_style: 'header', auth_param: 'Authorization', auth_prefix: 'AccessKey ' } }
  let(:query_attrs) { { auth_style: 'query', auth_param: 'access_token' } }

  describe '#client_source' do
    context 'with an auth style the generator does not model' do
      it 'fails at generation time instead of emitting invalid Ruby' do
        allow(vendor_definition).to receive(:auth_style).and_return('magic')

        expect { generator.client_source }
          .to raise_error(ArgumentError, /unsupported auth_style/)
      end
    end

    it 'produces frozen_string_literal Ruby with the right constants' do
      src = generator.client_source

      expect(src).to include('# frozen_string_literal: true')
      expect(src).to include('class AcmeGeneratedClient < BaseClient')
      expect(src).to include('API_ENDPOINT = "https://api.acme.dev/v1/whoami"')
    end

    it 'emits the unknown fallthrough for unmapped codes, never inactive', :aggregate_failures do
      src = generator.client_source
      else_branch = src[/else.*?end/m]

      expect(else_branch).to include('token_response(:unknown)')
      expect(else_branch).not_to include(':inactive')
    end

    it 'collapses codes with the same outcome into one when branch' do
      allow(vendor_definition).to receive(:compiled_status_map)
        .and_return({ 200 => :active, 202 => :active, 401 => :inactive })

      src = generator.client_source

      expect(src).to include('when 200, 202')
      expect(src.scan('token_response(:active)').size).to eq(1)
    end

    # A `when` for an explicitly-unknown code would duplicate the else body and
    # trip Lint/DuplicateBranch on the generated file.
    it 'lets explicitly mapped unknown codes fall through to the else branch', :aggregate_failures do
      allow(vendor_definition).to receive(:compiled_status_map)
        .and_return({ 200 => :active, 401 => :inactive, 403 => :unknown })

      src = generator.client_source

      expect(src).not_to include('when 403')
      expect(src.scan('token_response(:unknown)').size).to eq(1)
    end

    it 'notes the absent vendor doc URL when the definition has none' do
      allow(vendor_definition).to receive(:doc_url).and_return(nil)

      expect(generator.client_source).to include('The definition provided no vendor doc URL.')
    end

    it 'emits the declared header as the credential header' do
      allow(vendor_definition).to receive_messages(auth_style: 'header', auth_param: 'Acme-Api-Key')

      expect(generator.client_source).to include('{ "Acme-Api-Key" => token_value')
    end

    it 'emits basic auth with the token as the username' do
      allow(vendor_definition).to receive(:auth_style).and_return('basic_username')

      expect(generator.client_source).to include(%(Base64.strict_encode64("\#{token_value}:")))
    end

    it 'emits basic auth headers one per line so rubocop -a leaves them unchanged', :aggregate_failures do
      allow(vendor_definition).to receive(:auth_style).and_return('basic_username')

      src = generator.client_source

      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      expect(src).to match(%r{^\s*'Authorization' => "Basic .+",\n\s*'Accept' => 'application/json'$})
    end

    it 'keeps the headers on one line without extra headers' do
      expect(generator.client_source).to include("'Accept' => 'application/json' }")
    end

    it 'emits each extra header on its own line between the credential and Accept', :aggregate_failures do
      allow(vendor_definition).to receive(:extra_headers).and_return('Acme-Version' => '2024-01-01')

      src = generator.client_source

      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      expect(src).to match(
        %r{^\s*'Authorization' => "Bearer .+",\n\s*"Acme-Version" => "2024-01-01",\n\s*'Accept' => 'application/json'$}
      )
    end

    context 'with extra headers on other auth styles' do
      using RSpec::Parameterized::TableSyntax

      where(:auth_style, :credential_line) do
        'header'         | /^\s*"Acme-Api-Key" => token_value,$/
        'basic_username' | /^\s*'Authorization' => "Basic .+",$/
        'basic_password' | /^\s*'Authorization' => "Basic .+",$/
      end

      with_them do
        it 'emits valid Ruby with the credential on its own line', :aggregate_failures do
          allow(vendor_definition).to receive_messages(
            auth_style: auth_style, auth_param: 'Acme-Api-Key', extra_headers: { 'Acme-Version' => '2024-01-01' }
          )

          src = generator.client_source

          expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
          expect(src).to match(credential_line)
        end
      end
    end

    it 'emits the auth prefix in front of the token, one header per line', :aggregate_failures do
      allow(vendor_definition).to receive_messages(**prefix_attrs)

      src = generator.client_source

      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      expect(src).to match(%r{^\s*"Authorization" => "AccessKey #\{token_value\}",\n\s*'Accept' => 'application/json'$})
    end

    it 'emits basic auth with the token as the password and a fixed username' do
      allow(vendor_definition).to receive_messages(auth_style: 'basic_password', auth_param: 'api')

      expect(generator.client_source).to include(%(Base64.strict_encode64("api:\#{token_value}")))
    end

    it 'emits basic auth with an empty username when basic_password has no auth_param' do
      allow(vendor_definition).to receive_messages(auth_style: 'basic_password', auth_param: nil)

      expect(generator.client_source).to include(%(Base64.strict_encode64(":\#{token_value}")))
    end

    it 'emits basic_password headers one per line so rubocop -a leaves them unchanged', :aggregate_failures do
      allow(vendor_definition).to receive_messages(auth_style: 'basic_password', auth_param: 'api')

      src = generator.client_source

      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      expect(src).to match(%r{^\s*'Authorization' => "Basic .+",\n\s*'Accept' => 'application/json'$})
    end

    context 'with several regional hosts' do
      before do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)
      end

      it 'emits the hosts as an ordered constant and walks them in order', :aggregate_failures do
        src = generator.client_source

        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
        expect(src).to match(%r{API_ENDPOINTS = \[\n\s*"https://api.acme.dev/v1/whoami",\n\s*"https://api.eu.acme.dev/v1/whoami"\n\s*\]\.freeze})
        expect(src).to include('API_ENDPOINTS.each do |endpoint|')
        expect(src).not_to include('API_ENDPOINT =')
      end

      it 'lets the next host decide on the dead code and reports inactive only after the walk', :aggregate_failures do
        src = generator.client_source

        expect(src).to match(/when 401\n\s*nil\n/)
        expect(src.scan('token_response(:inactive)').size).to eq(1)
        expect(src).to match(/return result if result\n\s*end\n\n\s*token_response\(:inactive\)/)
      end
    end

    context 'with query auth' do
      before do
        allow(vendor_definition).to receive_messages(**query_attrs)
      end

      # rubocop:disable Lint/InterpolationCheck -- asserting the literal #{} in generated source
      it 'appends the encoded token to the endpoint and sends no credential header', :aggregate_failures do
        src = generator.client_source

        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
        expect(src).to include('"#{API_ENDPOINT}?access_token=#{ERB::Util.url_encode(token_value)}",')
        expect(src).to include("headers: { 'Accept' => 'application/json' }")
        expect(src).not_to include('Authorization')
      end

      it 'joins with & when the endpoint already has a query string' do
        allow(vendor_definition).to receive(:endpoint).and_return('https://api.acme.dev/v1/whoami?limit=1')

        expect(generator.client_source)
          .to include('"#{API_ENDPOINT}&access_token=#{ERB::Util.url_encode(token_value)}",')
      end

      it 'appends the token to each host of a region-split vendor' do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)

        expect(generator.client_source).to include('"#{endpoint}?access_token=#{ERB::Util.url_encode(token_value)}",')
      end

      it 'joins with & on a region-split vendor whose hosts carry a query string' do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts.map { |host| "#{host}?limit=1" })

        expect(generator.client_source).to include('"#{endpoint}&access_token=#{ERB::Util.url_encode(token_value)}",')
      end
      # rubocop:enable Lint/InterpolationCheck
    end

    it 'safely embeds an endpoint containing a single quote' do
      endpoint = "https://api.acme.example/v1/whoami?note=it's-fine"
      allow(vendor_definition).to receive(:endpoint).and_return(endpoint)

      src = generator.client_source

      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      expect(src).to include(endpoint)
    end

    it 'safely embeds quotes and backslashes in partner_name and token_type', :aggregate_failures do
      allow(vendor_definition).to receive_messages(
        token_type: %q(Bob's API token),
        partner_name: 'acme "prod" \\ vendor'
      )

      expect(generator.registry_entry).to include(%q("Bob's API token" =>))
      expect { RubyVM::InstructionSequence.compile(generator.client_source) }.not_to raise_error
      expect { RubyVM::InstructionSequence.compile("{ #{generator.registry_entry} }") }.not_to raise_error
    end
  end

  describe 'the generated client behaves correctly once loaded', :aggregate_failures do
    # Exercise the real produced code, proving the AI-assisted path yields a
    # working verifier. We eval the generated class body into an anonymous
    # subclass of BaseClient so nothing leaks into the global namespace.
    let(:generated_class) do
      klass = Class.new(Security::SecretDetection::PartnerTokens::BaseClient)
      klass.class_eval(generator.class_body_source, generator.client_path)
      # Give the anonymous class a real name so name-derived behaviour (error
      # tracking, inspect output) works exactly as it would for a generated,
      # required file.
      stub_const('Security::SecretDetection::PartnerTokens::AcmeGeneratedClient', klass)
      klass
    end

    let(:client) { generated_class.new }
    let(:valid_token) { "acme_#{'a' * 20}" }
    let(:response) { instance_double(Net::HTTPResponse) }

    it 'returns active on 200' do
      allow(response).to receive_messages(code: '200', body: '{}')
      allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

      expect(client.verify_token(valid_token).active?).to be(true)
    end

    it 'returns inactive on 401' do
      allow(response).to receive_messages(code: '401', body: '{}')
      allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

      expect(client.verify_token(valid_token).inactive?).to be(true)
    end

    it 'returns unknown on an unmapped code' do
      allow(response).to receive_messages(code: '418', body: '')
      allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

      expect(client.verify_token(valid_token).unknown?).to be(true)
    end

    context 'with extra headers' do
      before do
        allow(vendor_definition).to receive(:extra_headers).and_return('Acme-Version' => '2024-01-01')
      end

      it 'sends them with the request' do
        allow(response).to receive_messages(code: '200', body: '{}')
        allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

        client.verify_token(valid_token)

        expect(Integrations::Clients::HTTP).to have_received(:get)
          .with(anything, headers: hash_including('Acme-Version' => '2024-01-01'))
      end
    end

    context 'with an auth prefix' do
      before do
        allow(vendor_definition).to receive_messages(**prefix_attrs)
      end

      it 'sends the prefix in front of the token' do
        allow(response).to receive_messages(code: '200', body: '{}')
        allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

        client.verify_token(valid_token)

        expect(Integrations::Clients::HTTP).to have_received(:get)
          .with(anything, headers: hash_including('Authorization' => "AccessKey #{valid_token}"))
      end
    end

    context 'with several regional hosts' do
      let(:us_host) { regional_hosts.first }
      let(:eu_host) { regional_hosts.last }

      before do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)
      end

      def stub_host(endpoint, code:)
        host_response = instance_double(Net::HTTPResponse, code: code, body: '{}')
        allow(Integrations::Clients::HTTP).to receive(:get).with(endpoint, anything).and_return(host_response)
      end

      it 'returns active from the second host when the first rejects the token', :aggregate_failures do
        stub_host(us_host, code: '401')
        stub_host(eu_host, code: '200')

        expect(client.verify_token(valid_token).active?).to be(true)
        expect(Integrations::Clients::HTTP).to have_received(:get).twice
      end

      it 'returns inactive only when every host rejects the token', :aggregate_failures do
        stub_host(us_host, code: '401')
        stub_host(eu_host, code: '401')

        expect(client.verify_token(valid_token).inactive?).to be(true)
        expect(Integrations::Clients::HTTP).to have_received(:get).twice
      end

      it 'does not try the next host after a verdict other than the dead code', :aggregate_failures do
        stub_host(us_host, code: '418')

        expect(client.verify_token(valid_token).unknown?).to be(true)
        expect(Integrations::Clients::HTTP).to have_received(:get).once
      end
    end

    context 'with query auth' do
      before do
        allow(vendor_definition).to receive_messages(**query_attrs)
        allow(response).to receive_messages(code: '200', body: '{}')
        allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)
      end

      it 'sends the token as the query parameter and no credential header' do
        client.verify_token(valid_token)

        expect(Integrations::Clients::HTTP).to have_received(:get)
          .with("https://api.acme.dev/v1/whoami?access_token=#{valid_token}",
            headers: { 'Accept' => 'application/json' })
      end

      it 'percent-encodes reserved characters in the token' do
        client.verify_token('acme_a&b=c#d aaaaaaaaaaaaa/')

        expect(Integrations::Clients::HTTP).to have_received(:get)
          .with('https://api.acme.dev/v1/whoami?access_token=acme_a%26b%3Dc%23d%20aaaaaaaaaaaaa%2F', anything)
      end

      it 'appends the token to every host of a region-split vendor', :aggregate_failures do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)
        dead = instance_double(Net::HTTPResponse, code: '401', body: '{}')
        allow(Integrations::Clients::HTTP).to receive(:get)
          .with("https://api.acme.dev/v1/whoami?access_token=#{valid_token}", anything).and_return(dead)
        allow(Integrations::Clients::HTTP).to receive(:get)
          .with("https://api.eu.acme.dev/v1/whoami?access_token=#{valid_token}", anything).and_return(response)

        expect(client.verify_token(valid_token).active?).to be(true)
        expect(Integrations::Clients::HTTP).to have_received(:get).twice
      end
    end

    it 'raises on rate limit and service error' do
      allow(response).to receive_messages(code: '429', body: '')
      allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)
      expect { client.verify_token(valid_token) }.to raise_error(generated_class::RateLimitError)

      allow(response).to receive(:code).and_return('500')
      expect { client.verify_token(valid_token) }.to raise_error(generated_class::NetworkError)
    end

    it 'labels metrics and metadata with the vendor, not the class name' do
      allow(response).to receive_messages(code: '200', body: '{}')
      allow(Integrations::Clients::HTTP).to receive(:get).and_return(response)

      expect(client.verify_token(valid_token).metadata[:partner]).to eq('ACME')
    end
  end

  describe '#spec_source' do
    it 'generates a runnable spec referencing the class and guardrails' do
      src = generator.spec_source

      expect(src).to include('RSpec.describe Security::SecretDetection::PartnerTokens::AcmeGeneratedClient')
      expect(src).to include('unknown, never inactive')
      expect(src).to include("it_behaves_like 'a partner token client', http_method: :get")
    end

    it 'splits a long sample token across lines so the let stays within the line limit', :aggregate_failures do
      long_token = "acme_#{'a' * 140}"
      allow(vendor_definition).to receive(:sample_token).and_return(long_token)

      src = generator.spec_source

      expect(src).to include("let(:valid_token) do\n")
      expect(src).not_to include(long_token)
      expect(src.lines.map(&:length).max).to be <= 120
      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
    end

    it 'joins the split sample back into the original token' do
      long_token = "acme_#{'a' * 140}"
      allow(vendor_definition).to receive(:sample_token).and_return(long_token)

      let_body = generator.spec_source[/let\(:valid_token\) do\n(.*?)\n\s*end/m, 1]

      expect(eval(let_body)).to eq(long_token) # rubocop:disable Security/Eval -- the generated literal is the subject
    end

    it 'keeps a 94-character sample inline and splits a 95-character one', :aggregate_failures do
      inline_token = "acme_#{'a' * 89}"
      allow(vendor_definition).to receive(:sample_token).and_return(inline_token)
      inline_src = generator.spec_source

      allow(vendor_definition).to receive(:sample_token).and_return("#{inline_token}a")
      split_src = generator.spec_source

      expect(inline_src).to include("let(:valid_token) { #{inline_token.inspect} }")
      expect(inline_src.lines.map { |line| line.chomp.length }.max).to be <= 120
      expect(split_src).to include("let(:valid_token) do\n")
    end

    it 'generates error-branch contexts for mapped rate-limit and service-error codes', :aggregate_failures do
      src = generator.spec_source

      expect(src).to include('raise_error(described_class::RateLimitError)')
      expect(src).to include('raise_error(described_class::NetworkError)')
    end

    it 'generates a context for an explicitly mapped unknown code' do
      allow(vendor_definition).to receive(:compiled_status_map)
        .and_return({ 200 => :active, 401 => :inactive, 403 => :unknown })

      src = generator.spec_source

      expect(src).to include("context 'when the vendor maps a code to unknown' do")
    end

    it 'generates a context for each further code of a status outcome', :aggregate_failures do
      allow(vendor_definition).to receive(:compiled_status_map)
        .and_return({ 200 => :active, 403 => :active, 401 => :inactive, 410 => :inactive })

      src = generator.spec_source

      expect(src).to include("context 'when the vendor returns 403' do", "context 'when the vendor returns 410' do")
      expect(src).not_to include("context 'when the vendor returns 200' do")
      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
    end

    it 'generates an extra headers example that matches the request keywords', :aggregate_failures do
      allow(vendor_definition).to receive(:extra_headers).and_return('Acme-Version' => '2024-01-01')

      src = generator.spec_source

      expect(src).to include("it 'sends the extra headers' do")
      expect(src).to match(/^\s*expected_headers = \{\n\s*"Acme-Version" => "2024-01-01"\n\s*\}$/)
      expect(src).to include('.with(anything, headers: hash_including(expected_headers))')
      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
    end

    it 'expects the body keyword in the extra headers example for POST definitions' do
      allow(vendor_definition).to receive_messages(http_method: 'post', extra_headers: { 'Acme-Version' => '1' })

      expect(generator.spec_source).to include('headers: hash_including(expected_headers), body: anything')
    end

    it 'generates an auth prefix example that expects the prefixed header', :aggregate_failures do
      allow(vendor_definition).to receive_messages(**prefix_attrs)

      src = generator.spec_source

      expect(src).to include("it 'sends the auth prefix' do")
      expect(src).to include(%(expected_header = { "Authorization" => "AccessKey \#{valid_token}" }))
      expect(src).to include('.with(anything, headers: hash_including(expected_header))')
      expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
    end

    it 'expects the body keyword in the auth prefix example for POST definitions' do
      allow(vendor_definition).to receive_messages(http_method: 'post', **prefix_attrs)

      expect(generator.spec_source).to include('headers: hash_including(expected_header), body: anything')
    end

    it 'adds none of them for one code per status outcome, no extra headers and no prefix', :aggregate_failures do
      src = generator.spec_source

      expect(src).not_to include("context 'when the vendor returns")
      expect(src).not_to include('sends the extra headers')
      expect(src).not_to include('sends the auth prefix')
      expect(src).not_to include('query parameter')
      expect(src).not_to include('stub_host')
    end

    context 'with query auth' do
      before do
        allow(vendor_definition).to receive_messages(**query_attrs)
      end

      it 'generates an example expecting the token in the URL', :aggregate_failures do
        src = generator.spec_source

        expect(src).to include("it 'sends the token as the access_token query parameter' do")
        # rubocop:disable Lint/InterpolationCheck -- asserting the literal #{} in generated source
        expect(src).to include('expected_url = "#{described_class::API_ENDPOINT}?access_token=#{valid_token}"')
        # rubocop:enable Lint/InterpolationCheck
        expect(src).to include('.with(expected_url, headers: anything)')
        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      end

      it 'encodes the expected sample token when it has reserved characters' do
        allow(vendor_definition).to receive(:sample_token).and_return("acme_#{'a' * 19}/")

        # rubocop:disable Lint/InterpolationCheck -- asserting the literal #{} in generated source
        expect(generator.spec_source).to include('access_token=#{ERB::Util.url_encode(valid_token)}"')
        # rubocop:enable Lint/InterpolationCheck
      end

      it 'expects the body keyword for POST definitions' do
        allow(vendor_definition).to receive(:http_method).and_return('post')

        expect(generator.spec_source).to include('.with(expected_url, headers: anything, body: anything)')
      end

      # The client requests each host with the token appended, so a stub on the bare
      # host would never match and every per-host example would fail.
      it 'stubs each host of a region-split vendor with the token appended', :aggregate_failures do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)

        src = generator.spec_source

        # rubocop:disable Lint/InterpolationCheck -- asserting the literal #{} in generated source
        expect(src).to match(
          /receive\(:get\)\n\s*\.with\("#\{endpoint\}\?access_token=#\{valid_token\}", anything\)\n\s*\.and_return/
        )
        expect(src).to include('expected_url = "#{described_class::API_ENDPOINTS.first}?access_token=#{valid_token}"')
        # rubocop:enable Lint/InterpolationCheck
        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      end
    end

    context 'with several regional hosts' do
      before do
        allow(vendor_definition).to receive(:endpoints).and_return(regional_hosts)
      end

      it 'generates per-host examples around the mapped codes', :aggregate_failures do
        src = generator.spec_source

        expect(src).to include('def stub_host(endpoint, code:)')
        expect(src).to include("stub_host(endpoint, code: '401')")
        expect(src).to include("stub_host(described_class::API_ENDPOINTS.last, code: '200')")
        expect(src).to match(/it 'returns active' do\n.*?\n\s*end\n\n\s*it 'does not try the next host' do/m)
        expect(src).to match(/it 'returns inactive' do\n.*?\n\s*end\n\n\s*it 'tries every host first' do/m)
        expect(src).to include('.exactly(described_class::API_ENDPOINTS.size).times')
        expect { RubyVM::InstructionSequence.compile(src) }.not_to raise_error
      end
    end

    # Error outcomes and explicit unknown codes are optional in a definition,
    # unlike active/inactive which the contract requires.
    it 'notes missing optional mappings instead of emitting empty contexts', :aggregate_failures do
      allow(vendor_definition).to receive(:compiled_status_map)
        .and_return({ 200 => :active, 401 => :inactive })

      src = generator.spec_source

      expect(src).to include('# no rate_limit mapping declared')
      expect(src).to include('# no network_error mapping declared')
      expect(src).to include('# no explicit unknown mapping declared')
    end

    it 'notes a missing inactive mapping instead of emitting an empty context' do
      allow(vendor_definition).to receive(:compiled_status_map).and_return({ 200 => :active })

      src = generator.spec_source

      expect(src).to include('# no inactive mapping declared')
    end

    it 'notes a missing active mapping instead of emitting an empty context' do
      allow(vendor_definition).to receive(:compiled_status_map).and_return({ 401 => :inactive })

      src = generator.spec_source

      expect(src).to include('# no active mapping declared')
    end
  end

  describe '#client_path and #spec_path' do
    it 'derives both file names from the class name' do
      expect(generator.client_path)
        .to eq('ee/lib/security/secret_detection/partner_tokens/acme_generated_client.rb')
      expect(generator.spec_path)
        .to eq('ee/spec/lib/security/secret_detection/partner_tokens/acme_generated_client_spec.rb')
    end
  end

  describe '#registry_entry' do
    it 'produces a paste-ready ADR-006 registry line' do
      entry = generator.registry_entry

      expect(entry).to include(%("Acme API token" =>))
      expect(entry).to include('client_class: ::Security::SecretDetection::PartnerTokens::AcmeGeneratedClient')
      expect(entry).to include('rate_limit_key: :partner_acme_api')
    end

    it 'restricts new vendors to GSS findings' do
      expect(generator.registry_entry).to include('enabled_targets: [Scanners::GSS].freeze')
    end
  end
end
