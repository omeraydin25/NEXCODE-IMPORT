# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::MembersAdd,
  :clean_gitlab_redis_rate_limiting, feature_category: :consumables_cost_management do
  describe '#resolve' do
    it_behaves_like 'a rate limited spend profile mutation' do
      let(:client_method) { :add_spend_profile_members }
      let(:resolve_args) { { id: '7', user_ids: [owner.to_global_id], move_from_other_profiles: false } }
    end
  end
end
