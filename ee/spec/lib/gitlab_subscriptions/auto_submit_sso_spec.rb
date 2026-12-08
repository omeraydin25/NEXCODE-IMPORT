# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptions::AutoSubmitSso, feature_category: :subscription_management do
  describe '.url_params' do
    subject(:url_params) { described_class.url_params }

    it { is_expected.to eq({ auto_submit_sso: 'true' }) }

    context 'when the auto_submit_sso_on_purchase_links flag is disabled' do
      before do
        stub_feature_flags(auto_submit_sso_on_purchase_links: false)
      end

      it { is_expected.to eq({}) }
    end
  end
end
