# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'GroupUpdate', :saas, feature_category: :groups_and_projects do
  include GraphqlHelpers

  include_context 'with AI features licensed'

  let_it_be(:user) { create(:user) }

  let(:mutation) do
    graphql_mutation(:group_update, {
      full_path: group.full_path,
      duo_features_enabled: false,
      lock_duo_features_enabled: true
    }, 'errors group { id }')
  end

  let(:stored_duo_settings) do
    -> { group.reload.namespace_settings.slice(:duo_features_enabled, :lock_duo_features_enabled) }
  end

  before do
    stub_ee_application_setting(should_check_namespace_plan: true)
    group.add_owner(user)
    group.namespace_settings.update!(duo_features_enabled: true, lock_duo_features_enabled: false)
  end

  context 'when the group is on the free plan' do
    let_it_be_with_reload(:group) { create(:group_with_plan, plan: :free_plan) }

    it 'does not store or cascade the Duo settings' do
      expect(::Namespaces::CascadeDuoSettingsWorker).not_to receive(:perform_async)

      expect { post_graphql_mutation(mutation, current_user: user) }.not_to change(&stored_duo_settings)

      expect(graphql_errors).to be_nil
      expect(graphql_mutation_response(:group_update)['errors']).to be_empty
    end
  end

  context 'when the group is on the Ultimate plan' do
    let_it_be_with_reload(:group) { create(:group_with_plan, plan: :ultimate_plan) }

    it 'stores and cascades the Duo settings' do
      expect(::Namespaces::CascadeDuoSettingsWorker).to receive(:perform_async)

      post_graphql_mutation(mutation, current_user: user)

      expect(graphql_errors).to be_nil
      expect(stored_duo_settings.call).to eq('duo_features_enabled' => false, 'lock_duo_features_enabled' => true)
    end
  end
end
