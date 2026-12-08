# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::CiVariablesMigration::CiVariableScanner, feature_category: :secrets_management do
  subject(:scanner) { described_class.new(runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(60)) }

  # Built at runtime so no token-shaped literal is committed.
  let(:token) { "glpat-#{SecureRandom.alphanumeric(20)}" }
  let(:token_variable) { build_stubbed(:ci_variable, key: 'DEPLOY_TOKEN', value: token) }
  let(:other_token_variable) do
    build_stubbed(:ci_variable, key: 'REGISTRY_TOKEN', value: "glpat-#{SecureRandom.alphanumeric(20)}")
  end

  let(:harmless_variable) { build_stubbed(:ci_variable, key: 'NODE_ENV', value: 'production') }

  def stub_engine_response(status, results = [])
    allow_next_instance_of(Gitlab::SecretDetection::Core::Scanner) do |engine|
      allow(engine).to receive(:secrets_scan)
        .and_return(Gitlab::SecretDetection::Core::Response.new(status: status, results: results))
    end
  end

  describe '#scan' do
    it 'returns the rule that matched, keyed by variable ID, without the value', :aggregate_failures do
      findings = scanner.scan([token_variable, harmless_variable])

      expect(findings.keys).to contain_exactly(token_variable.id)
      expect(findings[token_variable.id].map(&:rule_id)).to contain_exactly('gitlab_personal_access_token')
      expect(findings.to_s).not_to include(token)
    end

    it 'gives rules that match an assignment the key, lowercased' do
      variable = build_stubbed(:ci_variable, key: 'MAILGUN_API_KEY', value: "key-#{SecureRandom.hex(16)}")

      expect(scanner.scan([variable]).keys).to contain_exactly(variable.id)
    end

    it 'finds matches in every batch' do
      stub_const("#{described_class}::BATCH_SIZE", 1)

      expect(scanner.scan([harmless_variable, token_variable]).keys).to contain_exactly(token_variable.id)
    end

    it 'skips and counts a batch that runs out of time', :aggregate_failures do
      stub_engine_response(Gitlab::SecretDetection::Core::Status::SCAN_TIMEOUT)

      expect(scanner.scan([token_variable, other_token_variable])).to be_empty
      expect(scanner.unscanned_count).to eq(2)
    end

    it 'skips and counts a variable the scanner could not scan', :aggregate_failures do
      stub_engine_response(Gitlab::SecretDetection::Core::Status::FOUND, [
        Gitlab::SecretDetection::Core::Finding.new(token_variable.id.to_s,
          Gitlab::SecretDetection::Core::Status::PAYLOAD_TIMEOUT),
        Gitlab::SecretDetection::Core::Finding.new(other_token_variable.id.to_s,
          Gitlab::SecretDetection::Core::Status::FOUND, 1, 'gitlab_personal_access_token', 'GitLab PAT')
      ])

      expect(scanner.scan([token_variable, other_token_variable]).keys).to contain_exactly(other_token_variable.id)
      expect(scanner.unscanned_count).to eq(1)
    end

    it 'skips a variable that timed out alone, which the scanner reports as a scan timeout',
      :aggregate_failures do
      stub_engine_response(Gitlab::SecretDetection::Core::Status::SCAN_TIMEOUT, [
        Gitlab::SecretDetection::Core::Finding.new(token_variable.id.to_s,
          Gitlab::SecretDetection::Core::Status::PAYLOAD_TIMEOUT)
      ])

      expect(scanner.scan([token_variable])).to be_empty
      expect(scanner.unscanned_count).to eq(1)
    end

    it 'skips and counts a variable whose value cannot be decrypted', :aggregate_failures do
      allow(token_variable).to receive(:value).and_raise(OpenSSL::Cipher::CipherError)

      expect(scanner.scan([token_variable, other_token_variable]).keys).to contain_exactly(other_token_variable.id)
      expect(scanner.unscanned_count).to eq(1)
    end

    it 'skips the scanner when no value in a batch can be decrypted', :aggregate_failures do
      allow(token_variable).to receive(:value).and_raise(OpenSSL::Cipher::CipherError)
      expect(Gitlab::SecretDetection::Core::Scanner).not_to receive(:new)

      expect(scanner.scan([token_variable])).to be_empty
      expect(scanner.unscanned_count).to eq(1)
    end

    it 'raises when a call times out because the deadline is near' do
      scanner = described_class.new(runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(10))
      stub_engine_response(Gitlab::SecretDetection::Core::Status::SCAN_TIMEOUT)

      expect { scanner.scan([token_variable]) }.to raise_error(described_class::DeadlineExceeded)
    end

    it 'raises once the deadline has passed' do
      scanner = described_class.new(runtime_limiter: Gitlab::Metrics::RuntimeLimiter.new(0))

      expect { scanner.scan([token_variable]) }.to raise_error(described_class::DeadlineExceeded)
    end

    it 'raises when the scanner fails as a whole' do
      stub_engine_response(Gitlab::SecretDetection::Core::Status::INPUT_ERROR)

      expect { scanner.scan([token_variable]) }
        .to raise_error(described_class::ScanError, 'Secret detection scan failed: INPUT_ERROR')
    end

    it 'keeps only the class of an unexpected error, whose message could quote the value', :aggregate_failures do
      allow_next_instance_of(Gitlab::SecretDetection::Core::Scanner) do |engine|
        allow(engine).to receive(:secrets_scan).and_raise(ArgumentError, "invalid payload #{token}")
      end

      expect { scanner.scan([token_variable]) }.to raise_error(described_class::ScanError) { |error|
        expect(error.message).to eq('Secret detection scan raised ArgumentError')
        expect(error.cause).to be_nil
      }
    end
  end
end
