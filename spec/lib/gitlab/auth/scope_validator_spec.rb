# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Auth::ScopeValidator, feature_category: :system_access do
  let(:user) { build(:user) }
  let(:env) { {} }
  let(:authenticator) do
    instance_double(Gitlab::Auth::RequestAuthenticator, request: instance_double(ActionDispatch::Request, env: env))
  end

  let(:validator) { described_class.new(user, authenticator) }

  describe '#valid_for?' do
    before do
      allow(authenticator).to receive(:valid_access_token?).and_return(true)
    end

    it 'validates the token once per permitted scope set' do
      3.times { validator.valid_for?(%i[api read_api]) }
      3.times { validator.valid_for?(%i[api read_api ai_workflows]) }

      expect(authenticator).to have_received(:valid_access_token?).twice
    end

    it 'returns the memoized result for each permitted scope set' do
      answers = { %i[api] => [false, true], %i[api read_api] => [true, false] }
      allow(authenticator).to receive(:valid_access_token?) { |scopes:| answers[scopes.map(&:name)].shift }

      2.times do
        expect(validator.valid_for?(%i[api])).to be(false)
        expect(validator.valid_for?(%i[api read_api])).to be(true)
      end
    end

    context 'when the token is not valid for the scopes' do
      before do
        allow(authenticator).to receive(:valid_access_token?).and_return(false)
      end

      it 'memoizes the negative result too' do
        expect(validator.valid_for?(%i[api])).to be(false)
        expect(validator.valid_for?(%i[api])).to be(false)

        expect(authenticator).to have_received(:valid_access_token?).once
      end
    end

    context 'without an API user' do
      let(:validator) { described_class.new(nil, authenticator) }

      it 'does not validate the token' do
        expect(validator.valid_for?(%i[api])).to be(true)
        expect(authenticator).not_to have_received(:valid_access_token?)
      end
    end

    context 'with no permitted scopes' do
      it 'does not validate the token' do
        expect(validator.valid_for?([])).to be(true)
        expect(authenticator).not_to have_received(:valid_access_token?)
      end
    end

    context 'when the validator is not request scoped' do
      let(:validator) { described_class.new(user, authenticator, request_scoped: false) }

      it 'validates the token on every call' do
        3.times { expect(validator.valid_for?(%i[api])).to be(true) }

        expect(authenticator).to have_received(:valid_access_token?).thrice
      end
    end

    context 'when the memoize_token_scope_validation feature flag is disabled' do
      before do
        stub_feature_flags(memoize_token_scope_validation: false)
      end

      it 'validates the token on every call' do
        3.times { expect(validator.valid_for?(%i[api])).to be(true) }

        expect(authenticator).to have_received(:valid_access_token?).thrice
      end

      it 'reads the flag once per validator' do
        allow(Feature).to receive(:enabled?).and_call_original

        3.times { validator.valid_for?(%i[api]) }

        expect(Feature).to have_received(:enabled?)
          .with(:memoize_token_scope_validation, Feature.current_request).once
      end
    end
  end

  describe '#ai_workflow_request?' do
    context 'when current_token_scopes includes ai_workflows' do
      it 'returns true' do
        allow(authenticator).to receive(:current_token_scopes).and_return(%w[api ai_workflows])

        expect(validator.ai_workflow_request?).to be(true)
      end
    end

    context 'when current_token_scopes includes ai_workflows as a symbol' do
      it 'returns true' do
        allow(authenticator).to receive(:current_token_scopes).and_return(%i[api ai_workflows])

        expect(validator.ai_workflow_request?).to be(true)
      end
    end

    context 'when current_token_scopes does not include ai_workflows' do
      it 'returns false' do
        allow(authenticator).to receive(:current_token_scopes).and_return(%w[api read_user])

        expect(validator.ai_workflow_request?).to be(false)
      end
    end

    context 'when current_token_scopes is empty (e.g. session request)' do
      it 'returns false' do
        allow(authenticator).to receive(:current_token_scopes).and_return([])

        expect(validator.ai_workflow_request?).to be(false)
      end
    end
  end

  describe '#permit_quick_actions?' do
    where(:scopes, :api_access, :permitted) do
      [
        [%w[api ai_workflows], true, false],
        [%w[mcp], false, false],
        [[:mcp], false, false],
        [%w[api mcp], true, true],
        [%w[api read_user], true, true],
        [[], false, true]
      ]
    end

    with_them do
      it 'returns whether quick actions are permitted' do
        allow(authenticator).to receive_messages(current_token_scopes: scopes, valid_access_token?: api_access)

        expect(validator.permit_quick_actions?).to be(permitted)
      end
    end

    context 'when the request is an MCP tool call' do
      let(:env) { { described_class::MCP_TOOL_CALL_ENV_KEY => true } }

      it 'does not permit quick actions for any token' do
        allow(authenticator).to receive(:current_token_scopes).and_return(%w[granular])

        expect(validator.permit_quick_actions?).to be(false)
      end
    end
  end
end
