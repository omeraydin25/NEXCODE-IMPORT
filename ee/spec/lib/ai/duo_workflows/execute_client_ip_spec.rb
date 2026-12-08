# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::ExecuteClientIp, feature_category: :duo_agent_platform do
  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:workflow) { create(:duo_workflows_workflow, user: user) }

  let(:ip_address) { '203.0.113.7' }

  describe '.sign' do
    it 'signs nothing without an IP' do
      expect(described_class.sign(ip: nil, workflow: workflow)).to be_nil
      expect(described_class.sign(ip: '', workflow: workflow)).to be_nil
    end
  end

  describe '.verify' do
    let(:signed_ip) { described_class.sign(ip: ip_address, workflow: workflow) }
    let(:workflow_id) { workflow.id.to_s }
    let(:verifying_user) { user }

    subject(:verified) { described_class.verify(signed_ip, workflow_id: workflow_id, user: verifying_user) }

    it 'returns the IP for the workflow and the user it was signed for' do
      expect(verified).to be_success
      expect(verified.payload).to eq(ip: ip_address)
    end

    context 'when the signature was tampered with' do
      let(:signed_ip) { "#{described_class.sign(ip: ip_address, workflow: workflow)}x" }

      it { is_expected.to be_error.and have_attributes(reason: :invalid) }
    end

    context 'when the claims were swapped under the same signature' do
      let(:signed_ip) do
        _, signature = described_class.sign(ip: ip_address, workflow: workflow).split('--')
        forged = Base64.strict_encode64({ ip: '198.51.100.1', workflow_id: workflow.id, user_id: user.id }.to_json)

        "#{forged}--#{signature}"
      end

      it { is_expected.to be_error.and have_attributes(reason: :invalid) }
    end

    context 'when it has expired' do
      it 'is refused' do
        signed_ip

        travel_to((described_class::EXPIRES_IN + 1.second).from_now) do
          expect(verified).to be_error.and have_attributes(reason: :invalid)
        end
      end
    end

    context 'when it was signed for another purpose' do
      let(:signed_ip) do
        ActiveSupport::MessageVerifier.new(
          Rails.application.key_generator.generate_key(described_class::PURPOSE), digest: 'SHA256', serializer: JSON
        ).generate({ 'ip' => ip_address, 'workflow_id' => workflow.id, 'user_id' => user.id }, purpose: 'other')
      end

      it { is_expected.to be_error.and have_attributes(reason: :invalid) }
    end

    context 'when the request executes another workflow' do
      let(:workflow_id) { (workflow.id + 1).to_s }

      it { is_expected.to be_error.and have_attributes(reason: :workflow_mismatch) }
    end

    context 'when the request authenticated as another user' do
      let(:verifying_user) { other_user }

      it { is_expected.to be_error.and have_attributes(reason: :user_mismatch) }
    end

    context 'when the header is not a signed IP' do
      let(:signed_ip) { ip_address }

      it { is_expected.to be_error.and have_attributes(reason: :invalid) }
    end
  end
end
