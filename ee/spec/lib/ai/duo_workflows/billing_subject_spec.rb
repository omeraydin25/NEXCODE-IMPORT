# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::BillingSubject, feature_category: :duo_agent_platform do
  let_it_be(:person) { create(:user) }
  let_it_be(:current_user) { create(:user) }
  let_it_be(:service_account) { create(:user, :service_account) }

  describe '.for' do
    subject(:billing_subject) { described_class.for(workflow: workflow, current_user: current_user) }

    context 'without a workflow' do
      let(:workflow) { nil }

      it { is_expected.to eq(current_user) }
    end

    context 'when billed to the person' do
      let(:workflow) { build(:duo_workflows_workflow, user: person, service_account: service_account) }

      it { is_expected.to eq(person) }
    end

    context 'when billed to the service account' do
      let(:workflow) do
        build(:duo_workflows_workflow, user: person, service_account: service_account,
          billing_subject: :service_account)
      end

      it { is_expected.to eq(service_account) }

      context 'when the service account was deleted' do
        before do
          workflow.service_account = nil
        end

        it 'bills the workflow user and logs it', :aggregate_failures do
          expect(Gitlab::AppLogger).to receive(:warn).with(
            hash_including(message: 'Billing service account missing, billing workflow user')
          )

          expect(billing_subject).to eq(person)
        end
      end
    end
  end
end
