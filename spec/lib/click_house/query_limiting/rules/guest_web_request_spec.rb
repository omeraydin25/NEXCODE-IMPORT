# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ClickHouse::QueryLimiting::Rules::GuestWebRequest, feature_category: :database do
  describe '.type' do
    it 'identifies the guest web request rule' do
      expect(described_class.type).to eq('guest_web_request')
    end
  end

  describe '.settings' do
    it 'sets read and execution limits for guest queries' do
      expect(described_class.settings).to include(
        max_rows_to_read: 10_000_000, max_bytes_to_read: 1.gigabyte, max_execution_time: 5, readonly: 2
      )
    end
  end

  describe '.applies?' do
    let(:user) { build_stubbed(:user) }
    let(:puma) { true }

    subject(:applies) { described_class.applies?(Labkit::Context.current) }

    before do
      allow(Gitlab::Runtime).to receive(:puma?).and_return(puma)
    end

    it 'applies to guest web requests' do
      expect(applies).to be(true)
    end

    it 'does not apply when a user is present' do
      Gitlab::ApplicationContext.with_context(user: user) do
        expect(applies).to be(false)
      end
    end

    context 'when the process is not puma' do
      let(:puma) { false }

      it { is_expected.to be(false) }
    end

    context 'when click_house_guest_query_limits is disabled' do
      before do
        stub_feature_flags(click_house_guest_query_limits: false)
      end

      it { is_expected.to be(false) }
    end

    it 'applies when there is no context' do
      expect(described_class.applies?(nil)).to be(true)
    end
  end
end
