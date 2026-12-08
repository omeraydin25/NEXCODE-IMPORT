# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Mutations::GitlabSubscriptions::BudgetCaps::SpendProfiles::Update, :clean_gitlab_redis_rate_limiting,
  feature_category: :consumables_cost_management do
  describe '#resolve' do
    it_behaves_like 'a rate limited spend profile mutation' do
      let(:client_method) { :update_spend_profile }
      let(:resolve_args) { { id: '7', name: 'Team A' } }
    end
  end
end
