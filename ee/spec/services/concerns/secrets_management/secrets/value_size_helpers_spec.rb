# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::Secrets::ValueSizeHelpers, :aggregate_failures, feature_category: :secrets_management do
  let(:helper) { Class.new { include SecretsManagement::Secrets::ValueSizeHelpers }.new }
  let(:secret) { SecretsManagement::ProjectSecret.new(name: 'TEST_SECRET') }

  describe '#secret_value_too_large?' do
    subject(:too_large) { helper.secret_value_too_large?(secret, value) }

    context 'when the value is nil' do
      let(:value) { nil }

      it 'returns false and adds no error' do
        expect(too_large).to be(false)
        expect(secret.errors).to be_empty
      end
    end

    context 'when the value is exactly the limit' do
      let(:value) { 'x' * described_class::MAX_SECRET_SIZE }

      it 'returns false and adds no error' do
        expect(too_large).to be(false)
        expect(secret.errors).to be_empty
      end
    end

    context 'when the value is one byte over the limit' do
      let(:value) { 'x' * (described_class::MAX_SECRET_SIZE + 1) }

      it 'returns true and adds the error' do
        expect(too_large).to be(true)
        expect(secret.errors.full_messages).to eq(['Length of secret value exceeds allowed limits (10k bytes).'])
      end
    end

    context 'when the value is over the limit in bytes but not in characters' do
      # 3,334 three-byte characters: 10,002 bytes
      let(:value) { '密' * 3334 }

      it 'returns true and adds the error' do
        expect(too_large).to be(true)
        expect(secret.errors.full_messages).to eq(['Length of secret value exceeds allowed limits (10k bytes).'])
      end
    end
  end
end
