# frozen_string_literal: true

require 'spec_helper'

RSpec.describe AntiAbuse::IdentityVerification::Settings, feature_category: :instance_resiliency do
  using RSpec::Parameterized::TableSyntax

  describe '.arkose_client_id' do
    subject { described_class.arkose_client_id }

    before do
      stub_application_setting(arkose_labs_client_xid: 'client_id')
    end

    it { is_expected.to eq 'client_id' }
  end

  describe '.arkose_client_secret' do
    subject { described_class.arkose_client_secret }

    before do
      stub_application_setting(arkose_labs_client_secret: 'client_secret')
    end

    it { is_expected.to eq 'client_secret' }
  end

  describe '.arkose_public_api_key' do
    subject { described_class.arkose_public_api_key }

    context 'when set in application settings' do
      let(:setting_value) { 'setting_public_key' }

      before do
        stub_application_setting(arkose_labs_public_api_key: setting_value)
      end

      it { is_expected.to eq setting_value }
    end

    context 'when NOT set in application settings' do
      let(:env_var_value) { 'env_var_public_key' }

      before do
        stub_env('ARKOSE_LABS_PUBLIC_KEY', env_var_value)
      end

      it { is_expected.to eq env_var_value }
    end
  end

  describe '.arkose_private_api_key' do
    subject { described_class.arkose_private_api_key }

    context 'when set in application settings' do
      let(:setting_value) { 'setting_value' }

      before do
        stub_application_setting(arkose_labs_private_api_key: setting_value)
      end

      it { is_expected.to eq setting_value }
    end

    context 'when NOT set in application settings' do
      let(:env_var_value) { 'env_var_value' }

      before do
        stub_env('ARKOSE_LABS_PRIVATE_KEY', env_var_value)
      end

      it { is_expected.to eq env_var_value }
    end
  end

  describe '.arkose_labs_domain' do
    subject { described_class.arkose_labs_domain }

    let(:setting_value) { 'setting_value' }

    before do
      stub_application_setting(arkose_labs_namespace: setting_value)
    end

    it { is_expected.to eq "#{setting_value}-api.arkoselabs.com" }
  end

  describe 'Arkose availability' do
    let_it_be(:a_user) { create(:user) }

    where(:enabled, :private_key, :public_key, :namespace, :fail_open, :qa_request, :user, :group_saml_user,
      :challenge_required, :fallback_required) do
      true  | 'private' | 'public' | 'namespace' | false | false | ref(:a_user) | false | true  | false
      true  | 'private' | 'public' | 'namespace' | false | false | nil          | false | true  | false
      true  | nil       | 'public' | 'namespace' | false | false | ref(:a_user) | false | false | false
      true  | 'private' | nil      | 'namespace' | false | false | ref(:a_user) | false | false | false
      true  | 'private' | 'public' | nil         | false | false | ref(:a_user) | false | false | false
      true  | nil       | 'public' | 'namespace' | true  | false | ref(:a_user) | false | false | false
      true  | 'private' | 'public' | 'namespace' | true  | false | ref(:a_user) | false | false | true
      true  | 'private' | 'public' | 'namespace' | true  | true  | ref(:a_user) | false | false | false
      true  | 'private' | 'public' | 'namespace' | true  | false | ref(:a_user) | true  | false | false
      true  | 'private' | 'public' | 'namespace' | false | true  | ref(:a_user) | false | false | false
      true  | 'private' | 'public' | 'namespace' | false | false | ref(:a_user) | true  | false | false
      true  | nil       | 'public' | 'namespace' | false | true  | ref(:a_user) | false | false | false
      false | 'private' | 'public' | 'namespace' | false | false | ref(:a_user) | false | false | false
      false | nil       | 'public' | 'namespace' | false | false | ref(:a_user) | false | false | false
      false | 'private' | 'public' | 'namespace' | true  | false | ref(:a_user) | false | false | false
    end

    with_them do
      before do
        stub_application_setting(arkose_labs_enabled: enabled, arkose_labs_namespace: namespace)

        allow(described_class).to receive_messages(
          arkose_private_api_key: private_key,
          arkose_public_api_key: public_key
        )

        allow(AntiAbuse::IdentityVerification::ArkoseFailOpen).to receive(:active?).and_return(fail_open)
        allow(::Gitlab::Qa).to receive(:request?).with('user_agent').and_return(qa_request)
        create(:group_saml_identity, user: user) if group_saml_user
      end

      it 'determines whether the challenge is required' do
        expect(described_class.arkose_challenge_required?(user: user, user_agent: 'user_agent'))
          .to eq(challenge_required)
      end

      it 'determines whether the fallback is required' do
        expect(described_class.arkose_fallback_required?(user: user, user_agent: 'user_agent'))
          .to eq(fallback_required)
      end
    end
  end

  describe '.arkose_data_exchange_key' do
    subject { described_class.arkose_data_exchange_key }

    context 'when set in application settings' do
      let(:setting_value) { 'setting_public_key' }

      before do
        stub_application_setting(arkose_labs_data_exchange_key: setting_value)
      end

      it { is_expected.to eq setting_value }
    end

    context 'when not set in application settings' do
      before do
        stub_application_setting(arkose_labs_data_exchange_key: nil)
      end

      it { is_expected.to be_nil }
    end
  end
end
