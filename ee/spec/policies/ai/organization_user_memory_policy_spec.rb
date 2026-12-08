# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::OrganizationUserMemoryPolicy, feature_category: :duo_agent_platform do
  include PolicyHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:other_user) { create(:user) }
  let_it_be(:organization) { create(:organization) }
  let_it_be(:memory) { create(:organization_ai_user_memory, user: user, organization: organization) }

  subject { described_class.new(policy_user, memory) }

  context 'when the user owns the memory' do
    let(:policy_user) { user }

    it { expect_allowed(:read_ai_user_memory) }
  end

  context 'when a different user accesses the memory' do
    let(:policy_user) { other_user }

    it { expect_disallowed(:read_ai_user_memory) }
  end

  context 'when the user is anonymous' do
    let(:policy_user) { nil }

    it { expect_disallowed(:read_ai_user_memory) }
  end
end
