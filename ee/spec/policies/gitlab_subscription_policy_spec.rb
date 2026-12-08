# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSubscriptionPolicy, :saas, feature_category: :consumables_cost_management do
  let(:group) { build(:group) }
  let(:owner) { build(:user) }
  let(:subscription) { build(:gitlab_subscription, namespace: group) }

  subject(:policy) { described_class.new(owner, subscription) }

  it { is_expected.to delegate_to(GroupPolicy) }
end
