# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Clusters::Agents::UrlConfiguration, feature_category: :deployment_management do
  # `freeze: false` is required in this spec: one or more `let_it_be` subjects
  # cannot be frozen by default (deep_freeze traversal failure, a non-AR
  # subject, or an in-memory mutation that survives reload/refind). Do not
  # drop these opt-outs or convert them to `let_it_be_with_reload`/`refind`
  # (see gitlab-org/gitlab#602925).
  let_it_be(:agent, freeze: false) { create(:cluster_agent) }

  subject { create(:cluster_agent_url_configuration, agent: agent) }

  it { is_expected.to belong_to(:agent).class_name('::Clusters::Agent').required }
  it { is_expected.to belong_to(:project).class_name('::Project').required }
  it { is_expected.to belong_to(:created_by_user).class_name('User').optional }

  it { is_expected.to define_enum_for(:status).with_values(active: 0, revoked: 1) }
  it { is_expected.to nullify_if_blank(:client_cert, :client_key, :ca_cert, :tls_host) }

  describe 'after hooks' do
    subject(:record) { build(:cluster_agent_url_configuration, agent: agent) }

    context 'when model is created' do
      # Created, not built: the `after_create` callback is the thing under test. While this used
      # `record` (which is built) the example only passed when an earlier example in the file had
      # already flipped the flag on the shared `agent`, and the file is randomly ordered.
      it 'sets agent as receptive' do
        url_configuration = create(:cluster_agent_url_configuration, agent: agent)

        expect(url_configuration.agent.is_receptive).to be(true)
      end
    end

    context 'when model is destroyed' do
      it 'unsets agent as receptive' do
        record.destroy!

        expect(agent.is_receptive).to be(false)
      end
    end
  end

  describe 'validations' do
    describe 'url' do
      subject(:record) { build(:cluster_agent_url_configuration, agent: agent) }

      before do
        record.url = url
        record.validate
      end

      context 'with a valid url' do
        let(:url) { 'grpc://agent.example.com' }

        it 'adds no url error' do
          expect(record.errors[:url]).to be_empty
        end
      end

      context 'with an invalid url' do
        let(:url) { 'https://agent.example.com' }

        it 'adds a blocked scheme error to url' do
          expect(record.errors[:url]).to match_array(['is blocked: Only allowed schemes are grpc, grpcs'])
        end
      end

      # KAS connects to this URL, so it must not be usable to reach services that the user who
      # configures the agent can't reach themselves. `:permit_dns` is needed because the URLs
      # below are literal addresses that the validator resolves, and the suite stubs resolution
      # of everything outside of a few local ranges out.
      [
        'grpc://127.0.0.1:9999',
        'grpc://[::1]:9999',
        'grpc://localhost:9999',
        'grpc://169.254.169.254', # cloud metadata endpoint
        'grpc://10.0.0.1:9999',
        'grpc://172.16.0.1:9999',
        'grpc://192.168.1.1:9999'
      ].each do |local_url|
        context "with #{local_url}, which points at the local network", :permit_dns do
          let(:url) { local_url }

          it 'is rejected' do
            expect(record.errors[:url]).to be_present
          end
        end
      end

      # AddressableUrlValidator reads ApplicationSetting.current rather than
      # Gitlab::CurrentSettings (to avoid a validation cycle), and the suite runs with in-memory
      # settings, so there is no row for stub_application_setting to stub without this.
      context 'when an administrator allows requests to the local network', :permit_dns do
        let(:url) { 'grpc://10.0.0.1:9999' }

        let!(:settings) { create(:application_setting) }

        before do
          stub_application_setting(allow_local_requests_from_web_hooks_and_services: true)
          record.url = url
          record.validate
        end

        it 'accepts a local address' do
          expect(record.errors[:url]).to be_empty
        end

        context 'with a cloud metadata endpoint' do
          let(:url) { 'grpc://169.254.169.254:9999' }

          it 'still rejects it' do
            expect(record.errors[:url])
              .to match_array(['is blocked: Requests to cloud metadata endpoints are not allowed'])
          end
        end
      end

      context 'when the local address is on the outbound requests allowlist', :permit_dns do
        let(:url) { 'grpc://10.0.0.1:9999' }

        let!(:settings) { create(:application_setting) }

        before do
          stub_application_setting(outbound_local_requests_whitelist: ['10.0.0.1'])
          record.url = url
          record.validate
        end

        it 'accepts the address' do
          expect(record.errors[:url]).to be_empty
        end
      end

      # The documentation points administrators at the allowlist, which accepts hostnames too.
      context 'when the host is on the outbound requests allowlist', :permit_dns do
        let(:url) { 'grpc://localhost:9999' }

        let!(:settings) { create(:application_setting) }

        before do
          stub_application_setting(outbound_local_requests_whitelist: ['localhost'])
          record.url = url
          record.validate
        end

        it 'accepts the host' do
          expect(record.errors[:url]).to be_empty
        end
      end

      # KAS re-checks every address it resolves, which is what covers this case.
      context 'with a host that cannot be resolved' do
        let(:url) { 'grpc://does-not-resolve.example.com:9999' }

        before do
          allow(Addrinfo).to receive(:getaddrinfo).and_raise(SocketError, 'getaddrinfo: nodename nor servname provided')
          record.url = url
          record.validate
        end

        it 'is accepted, because what it resolves to is not knowable here' do
          expect(record.errors[:url]).to be_empty
        end
      end

      # These don't parse as IP addresses, so only the resolved address gives them away. That's
      # what KAS's resolved-address check is for, and the validator resolves here too.
      ['grpc://127.1:9999', 'grpc://2130706433:9999'].each do |obfuscated_url|
        context "with #{obfuscated_url}, an obfuscated loopback address", :permit_dns do
          let(:url) { obfuscated_url }

          it 'is rejected' do
            expect(record.errors[:url]).to be_present
          end
        end
      end

      # A trailing dot stops getaddrinfo() from reading the host as an IP address, and it doesn't
      # resolve as a name either, so this is accepted here - and is equally unreachable for KAS.
      context 'with a trailing dot after a loopback address', :permit_dns do
        let(:url) { 'grpc://127.0.0.1.:9999' }

        it 'is accepted, because the host resolves to nothing' do
          expect(record.errors[:url]).to be_empty
        end
      end

      context 'with a blank url' do
        let(:url) { nil }

        it 'is rejected' do
          expect(record.errors[:url]).to include("can't be blank")
        end
      end
    end

    describe 'url of an existing record', :permit_dns do
      let(:url_configuration) do
        record = build(:cluster_agent_url_configuration, agent: agent, project: agent.project)
        record.url = 'grpc://127.0.0.1:9999'
        record.save!(validate: false)
        record.reload
      end

      # A record stored before this validation existed must stay updatable. KAS applies the same
      # restrictions every time it connects, so it isn't connected to either way.
      it 'does not invalidate the record' do
        expect(url_configuration).to be_valid
      end

      it 'is validated once the url changes' do
        url_configuration.url = 'grpc://10.0.0.1:9999'

        expect(url_configuration).not_to be_valid
        expect(url_configuration.errors[:url]).to be_present
      end

      it 'reports a blanked url only as blank' do
        url_configuration.url = ''

        expect(url_configuration).not_to be_valid
        expect(url_configuration.errors[:url]).to match_array(["can't be blank"])
      end
    end

    describe 'public_key and private_key length validations' do
      it 'rejects oversized public_key' do
        url_configuration = create(:cluster_agent_url_configuration, agent: agent)
        url_configuration.public_key = "\x00" * (described_class::PUBLIC_KEY_MAX_LENGTH + 1)

        expect(url_configuration).not_to be_valid
      end

      it 'rejects oversized private_key' do
        url_configuration = create(:cluster_agent_url_configuration, :public_key_auth, agent: agent)
        url_configuration.private_key = "\x00" * (described_class::PRIVATE_KEY_MAX_LENGTH + 1)

        expect(url_configuration).not_to be_valid
      end

      it 'does not invalidate existing records' do
        url_configuration = create(:cluster_agent_url_configuration, :public_key_auth, agent: agent)
        url_configuration.public_key = 'A' * (described_class::PUBLIC_KEY_MAX_LENGTH + 1)
        url_configuration.private_key = 'A' * (described_class::PRIVATE_KEY_MAX_LENGTH + 1)
        url_configuration.save!(validate: false)

        expect(url_configuration.reload).to be_valid
      end
    end

    context 'for certificate auth' do
      subject(:record) { build(:cluster_agent_url_configuration, :certificate_auth, agent: agent) }

      describe 'client_cert' do
        before do
          record.client_cert = cert
          record.validate
        end

        context 'with an invalid certificate' do
          let(:cert) { 'invalid' }

          it 'adds an invalid PEM certificate error to client_cert' do
            expect(record.errors[:client_cert]).to eq(['must be a valid PEM certificate'])
          end
        end

        context 'with a valid certificate' do
          let(:cert) { File.read(Rails.root.join('spec/fixtures/clusters/sample_cert.pem')) }

          it 'adds no client_cert error' do
            expect(record.errors[:client_cert]).to be_empty
          end
        end
      end

      describe 'client_key' do
        before do
          record.client_key = key
          record.validate
        end

        context 'with an invalid key' do
          let(:key) { 'invalid' }

          it 'adds an invalid PEM private key error to client_key' do
            expect(record.errors[:client_key]).to eq(['must be a valid PEM private key'])
          end
        end

        context 'with a valid key' do
          let(:key) { File.read(Rails.root.join('spec/fixtures/clusters/sample_key.key')) }

          it 'adds no client_key error' do
            expect(record.errors[:client_key]).to be_empty
          end
        end
      end

      it { is_expected.to validate_absence_of(:private_key) }
    end

    context 'for public key auth' do
      subject { create(:cluster_agent_url_configuration, :public_key_auth, agent: agent) }

      it { is_expected.to validate_presence_of(:private_key) }

      it { is_expected.to validate_absence_of(:client_cert) }
      it { is_expected.to validate_absence_of(:client_key) }
    end

    describe 'ca_cert' do
      subject(:record) { build(:cluster_agent_url_configuration, agent: agent) }

      before do
        record.ca_cert = cert
        record.validate
      end

      context 'with an invalid certificate' do
        let(:cert) { 'invalid' }

        it 'adds an invalid PEM certificate error to ca_cert' do
          expect(record.errors[:ca_cert]).to eq(['must be a valid PEM certificate'])
        end
      end

      context 'with a valid certificate' do
        let(:cert) { File.read(Rails.root.join('spec/fixtures/clusters/sample_cert.pem')) }

        it 'adds no ca_cert error' do
          expect(record.errors[:ca_cert]).to be_empty
        end
      end

      context 'with an empty cert' do
        let(:cert) { nil }

        it 'adds no ca_cert error' do
          expect(record.errors[:ca_cert]).to be_empty
        end
      end
    end

    describe 'tls_host' do
      subject(:record) { build(:cluster_agent_url_configuration, agent: agent) }

      before do
        record.tls_host = host
        record.validate
      end

      context 'with an invalid host' do
        let(:host) { 'https://exmple.com/path' }

        it 'adds an invalid hostname error to tls_host' do
          expect(record.errors[:tls_host]).to eq(['must be a valid hostname!'])
        end
      end

      context 'with a valid host' do
        let(:host) { 'host.example.com' }

        it 'adds no tls_host error' do
          expect(record.errors[:tls_host]).to be_empty
        end
      end

      context 'with an empty host' do
        let(:host) { nil }

        it 'adds no tls_host error' do
          expect(record.errors[:tls_host]).to be_empty
        end
      end
    end
  end
end
