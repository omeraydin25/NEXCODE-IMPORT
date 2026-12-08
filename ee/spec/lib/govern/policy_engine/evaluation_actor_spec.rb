# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Govern::PolicyEngine::EvaluationActor, feature_category: :security_policy_management do
  let_it_be(:organization) { create(:organization) }

  it 'reports as the organization admin bot' do
    expect(described_class.for(organization.id))
      .to eq(Users::Internal.in_organization(organization.id).admin_bot)
  end
end
