# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::DuoWorkflows::RunIdentity, feature_category: :duo_agent_platform do
  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:service_account) { create(:user, :service_account) }

  let(:workflow) do
    create(:duo_workflows_workflow, user: user, project: project, service_account: service_account)
  end

  subject(:identity) { described_class.new(workflow, runtime: runtime) }

  describe '#refusal' do
    context 'with a service account' do
      using RSpec::Parameterized::TableSyntax

      where(:runtime) { %i[ci workhorse] }

      with_them do
        it 'acts as the service account', :aggregate_failures do
          expect(identity.refusal).to be_nil
          expect(identity.service_account).to eq(service_account)
        end
      end

      context 'when the session is namespace-level' do
        let(:runtime) { :workhorse }
        let(:workflow) do
          create(:duo_workflows_workflow, user: user, namespace: group, service_account: service_account)
        end

        it 'refuses instead of acting as the user' do
          expect(identity.refusal.reason).to eq(:unsupported_identity)
        end
      end
    end

    context 'without a service account' do
      let(:workflow) { create(:duo_workflows_workflow, user: user, project: project) }

      context 'on Workhorse' do
        let(:runtime) { :workhorse }

        it 'acts as the user', :aggregate_failures do
          expect(identity.refusal).to be_nil
          expect(identity).not_to be_service_account
        end
      end

      context 'on CI' do
        let(:runtime) { :ci }

        it 'refuses, because CI runs only as a service account', :aggregate_failures do
          expect(identity.refusal.reason).to eq(:unsupported_identity)
          expect(identity.refusal.message).to eq('Service account is required for CI execution')
        end
      end
    end
  end
end
