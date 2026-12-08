# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Users::TwoFactorRecoveryCodesAuditor, feature_category: :system_access do
  let_it_be(:user) { create(:user, :two_factor) }

  describe '#execute' do
    it 'audits the regeneration with its source' do
      expect(::Gitlab::Audit::Auditor).to receive(:audit).with(
        name: 'user_two_factor_recovery_codes_regenerated',
        author: user,
        scope: user,
        target: user,
        message: 'Regenerated two-factor authentication recovery codes (ssh)',
        additional_details: { source: 'ssh' }
      )

      described_class.new(user, source: :ssh).execute
    end

    context 'when the user is an enterprise user' do
      let_it_be(:group) { create(:group) }
      let_it_be(:user) { create(:enterprise_user, :two_factor, enterprise_group: group) }

      it 'scopes the event to the enterprise group' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(scope: group))

        described_class.new(user, source: :web).execute
      end
    end

    context 'with an unknown source' do
      it 'raises an error' do
        expect { described_class.new(user, source: :api).execute }.to raise_error(ArgumentError, /Unknown source/)
      end
    end
  end
end
