# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::UserAdminRolePolicy, feature_category: :permissions do
  it { expect(described_class).to delegate_to(GlobalPolicy) }
end
