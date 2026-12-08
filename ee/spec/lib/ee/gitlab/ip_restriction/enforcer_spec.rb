# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::IpRestriction::Enforcer, feature_category: :system_access do
  describe '#allows_current_ip?' do
    let(:group) { create(:group) }
    let(:current_ip) { '192.168.0.2' }

    shared_examples 'ip_restriction' do
      context 'without restriction' do
        it { is_expected.to be_truthy }
      end

      context 'with restriction' do
        before do
          stub_application_setting(globally_allowed_ips: "")

          ranges.each do |range|
            create(:ip_restriction, group: group, range: range)
          end
        end

        context 'when address is within one of the ranges' do
          let(:ranges) { ['192.168.0.0/24', '255.255.255.224/27'] }

          it { is_expected.to be_truthy }
        end

        context 'when address is outside all of the ranges' do
          let(:ranges) { ['10.0.0.0/8', '255.255.255.224/27'] }

          it { is_expected.to be_falsey }

          context 'when address is in globally allowed ip range' do
            before do
              stub_application_setting(globally_allowed_ips: "192.168.0.0/24")
            end

            it { is_expected.to be_truthy }

            context 'when address is outside globally allowed ip range' do
              before do
                stub_application_setting(globally_allowed_ips: "255.168.0.0/24")
              end

              it { is_expected.to be_falsey }
            end
          end
        end
      end
    end

    subject { described_class.new(group).allows_current_ip? }

    before do
      allow(Gitlab::IpAddressState).to receive(:current).and_return(current_ip)
      stub_licensed_features(group_ip_restriction: true)
    end

    it_behaves_like 'ip_restriction'

    context 'when group_ip_restriction feature is disabled' do
      before do
        stub_licensed_features(group_ip_restriction: false)
      end

      it { is_expected.to be_truthy }
    end

    context 'when usage ping is enabled' do
      before do
        allow(License).to receive(:current).and_return(nil)
        stub_application_setting(usage_ping_enabled: true)
      end

      context 'when usage_ping_features_enabled is enabled' do
        before do
          stub_application_setting(usage_ping_features_enabled: true)
        end

        it_behaves_like 'ip_restriction'
      end

      context 'when usage_ping_features_enabled is disabled' do
        before do
          stub_application_setting(usage_ping_features_enabled: false)
        end

        it { is_expected.to be_truthy }
      end
    end

    context 'when usage ping is disabled' do
      before do
        stub_licensed_features(group_ip_restriction: false)
        stub_application_setting(usage_ping_enabled: false)
      end

      it { is_expected.to be_truthy }
    end

    context 'without a group' do
      let(:group) { nil }

      it { is_expected.to be(true) }
    end

    context 'without a current IP address' do
      let(:current_ip) { nil }

      it 'does not check the license' do
        expect(group).not_to receive(:licensed_feature_available?)

        is_expected.to be_truthy
      end
    end

    context 'with a request store', :request_store do
      let(:subgroup) { create(:group, parent: group) }

      before do
        stub_application_setting(globally_allowed_ips: "")
        create(:ip_restriction, group: group, range: '10.0.0.0/8')
      end

      it 'checks the top-level group once for all of its groups' do
        expect(described_class.new(group).allows_current_ip?).to be(false)

        recorder = ActiveRecord::QueryRecorder.new do
          expect(described_class.new(subgroup).allows_current_ip?).to be(false)
        end

        expect(recorder.log).not_to include(a_string_including('FROM "ip_restrictions"'))
      end

      it 'checks again for another top-level group' do
        other_group = create(:group)

        expect(described_class.new(group).allows_current_ip?).to be(false)
        expect(described_class.new(other_group).allows_current_ip?).to be(true)
      end

      it 'checks again for another IP address' do
        expect(described_class.new(group).allows_current_ip?).to be(false)

        allow(Gitlab::IpAddressState).to receive(:current).and_return('10.0.0.1')

        expect(described_class.new(subgroup).allows_current_ip?).to be(true)
      end
    end
  end
end
