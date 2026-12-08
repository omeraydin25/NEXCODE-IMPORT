# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SecretsManagement::ProvisionProjectSecretsManagerWorker, feature_category: :secrets_management do
  let(:worker) { described_class.new }

  describe '#perform' do
    let_it_be(:user) { create(:user) }
    let_it_be(:secrets_manager) { create(:project_secrets_manager) }

    it 'does nothing' do
      expect(SecretsManagement::ProjectSecretsManagers::ProvisionService).not_to receive(:new)

      expect { worker.perform(user.id, secrets_manager.id) }.not_to change { secrets_manager.reload.attributes }
    end

    it_behaves_like 'an idempotent worker' do
      let(:job_args) { [user.id, secrets_manager.id] }
    end
  end
end
