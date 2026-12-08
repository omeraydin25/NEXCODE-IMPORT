# frozen_string_literal: true

require 'spec_helper'
require_migration!

RSpec.describe DeleteMobileDevicePushSubscriptionsWithoutTokenDigest, migration: :gitlab_main_user,
  feature_category: :mobile do
  let(:organizations) { table(:organizations) }
  let(:users) { table(:users) }
  let(:subscriptions) { table(:mobile_device_push_subscriptions) }

  let(:organization) { organizations.create!(path: 'org') }
  let(:user) do
    users.create!(email: 'user@example.com', username: 'user', projects_limit: 10, organization_id: organization.id)
  end

  def create_subscription(**attributes)
    subscriptions.create!(user_id: user.id, device_token: { 'p' => SecureRandom.hex(16) }, **attributes)
  end

  describe '#up' do
    before do
      stub_const("#{described_class}::BATCH_SIZE", 1)
    end

    it 'deletes the rows without a digest and keeps the others' do
      create_subscription(device_token_digest: nil)
      create_subscription(device_token_digest: nil, apns_environment: 1)
      kept = create_subscription(device_token_digest: Digest::SHA256.hexdigest('token'))

      migrate!

      expect(subscriptions.pluck(:id)).to contain_exactly(kept.id)
    end
  end
end
