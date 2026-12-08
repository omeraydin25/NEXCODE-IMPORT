# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authn::Tokens::CiJobToken, feature_category: :system_access do
  let_it_be(:user) { create(:user) }
  let(:ci_build) { create(:ci_build, status: :running) }
  let(:token_type) { ::Authn::Tokens::CiJobToken }

  subject(:token) { described_class.new(plaintext, :api_admin_token) }

  context 'with valid ci build token' do
    let(:plaintext) { ci_build.token }
    let(:valid_revocable) { ci_build }

    it_behaves_like 'finding the valid revocable'

    context 'when the job is not running' do
      let!(:plaintext) { ci_build.token }

      before do
        ci_build.success!
      end

      it 'is not found' do
        expect(token.revocable).to be_nil
      end
    end

    context 'with custom instance prefix' do
      let_it_be(:instance_prefix) { 'instanceprefix' }
      let_it_be(:default_prefix) { Ci::Build::TOKEN_PREFIX }

      before do
        stub_application_setting(instance_token_prefix: instance_prefix)
        allow(ci_build).to receive_message_chain(:namespace, :root_ancestor, :namespace_settings,
          :jwt_ci_cd_job_token_enabled?).and_return(true)
      end

      it_behaves_like 'finding the valid revocable'
      it_behaves_like 'contains instance prefix when enabled'
    end

    describe '#revoke!' do
      it 'does not support revocation yet', :aggregate_failures do
        response = token.revoke!(user)

        expect(response).to be_error
        expect(response.message).to eq('Unsupported token type')
      end
    end
  end

  describe '.prefix?' do
    using RSpec::Parameterized::TableSyntax

    where(:token_string, :flag_enabled, :expected) do
      'glcbt-abc'                | true  | true
      'instanceprefix-glcbt-abc' | true  | true
      'otherprefix-glcbt-abc'    | true  | false
      'other-prefix-glcbt-abc'   | true  | false
      'glpat-abc'                | true  | false
      'glcbt-abc'                | false | true
      'instanceprefix-glcbt-abc' | false | false
    end

    with_them do
      before do
        stub_feature_flags(custom_prefix_for_all_token_types: flag_enabled)
        stub_application_setting(instance_token_prefix: 'instanceprefix')
      end

      it { expect(described_class.prefix?(token_string)).to be(expected) }
    end
  end

  describe '.prefix_for_authentication?' do
    using RSpec::Parameterized::TableSyntax

    where(:token_string, :expected) do
      'glcbt-abc'                | true
      'instanceprefix-glcbt-abc' | true
      'otherprefix-glcbt-abc'    | true
      'other-prefix-glcbt-abc'   | false
      '-glcbt-abc'               | false
      'glpat-abc'                | false
    end

    with_them do
      before do
        stub_application_setting(instance_token_prefix: 'instanceprefix')
      end

      it { expect(described_class.prefix_for_authentication?(token_string)).to be(expected) }

      context 'when feature flag custom_prefix_for_all_token_types is disabled' do
        before do
          stub_feature_flags(custom_prefix_for_all_token_types: false)
        end

        it { expect(described_class.prefix_for_authentication?(token_string)).to be(expected) }
      end
    end

    context 'when the configured instance prefix contains a hyphen' do
      before do
        # Saved before the format validation allowed only letters and digits
        stub_application_setting(instance_token_prefix: 'my-org')
      end

      it 'recognizes a token created with the configured prefix' do
        expect(described_class.prefix_for_authentication?('my-org-glcbt-abc')).to be(true)
      end
    end
  end

  it_behaves_like 'token handling with unsupported token type'
end
