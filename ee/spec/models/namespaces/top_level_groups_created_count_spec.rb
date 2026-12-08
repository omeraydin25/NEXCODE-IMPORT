# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::TopLevelGroupsCreatedCount, :saas_enforce_top_level_group_limits, feature_category: :groups_and_projects do
  let_it_be(:user) { create(:user) }
  let_it_be(:groups) { create_list(:group, 2, creator: user) }

  subject(:created_count) { described_class.new(user) }

  def stored_count
    AntiAbuse::UserMetadata.metric(user.id, :top_level_groups_created_count)
  end

  before_all do
    create(:group, parent: groups.first, creator: user)
  end

  describe '#value' do
    context 'when no count is stored yet' do
      it 'returns the number of top-level groups the user created and stores it' do
        expect(created_count.value).to eq(2)
        expect(stored_count).to eq(2)
      end
    end

    context 'when a count is stored' do
      before do
        AntiAbuse::UserMetadata.initialize_metric(user.id, :top_level_groups_created_count, 5)
      end

      it 'returns the stored count' do
        expect(created_count.value).to eq(5)
      end
    end
  end

  context 'when the top_level_group_creation_tracking feature flag is disabled' do
    before do
      stub_feature_flags(top_level_group_creation_tracking: false)
      AntiAbuse::UserMetadata.initialize_metric(user.id, :top_level_groups_created_count, 5)
    end

    it 'returns the live count and ignores the stored count' do
      expect(created_count.value).to eq(2)
    end

    it 'does not increment the stored count' do
      expect { created_count.increment!(groups.first) }.not_to change { stored_count }
    end
  end

  describe '#increment!' do
    let(:group) { groups.first }

    context 'when no count is stored yet' do
      it 'starts from the live count without the given group' do
        created_count.increment!(group)

        expect(stored_count).to eq(2)
      end

      it 'does not store a count when the limit does not apply to the user' do
        create(:user_custom_attribute, user: user, key: UserCustomAttribute::TOP_LEVEL_GROUP_LIMIT_EXEMPT,
          value: 'true')

        expect(user).not_to receive(:created_namespace_details)

        created_count.increment!(group)

        expect(stored_count).to be_nil
      end
    end

    context 'when a count is stored' do
      before do
        AntiAbuse::UserMetadata.initialize_metric(user.id, :top_level_groups_created_count, 5)
      end

      it 'increments the stored count' do
        created_count.increment!(group)

        expect(stored_count).to eq(6)
      end

      it 'does not count the live groups' do
        expect(user).not_to receive(:created_namespace_details)

        created_count.increment!(group)
      end

      it 'does not check whether the limit applies to the user' do
        expect(::Namespaces::TopLevelGroupLimit).not_to receive(:exempt?)

        created_count.increment!(group)
      end
    end

    context 'when the given group was created by someone else' do
      let(:group) { create(:group) }

      it 'starts from the live count and adds the group' do
        created_count.increment!(group)

        expect(stored_count).to eq(3)
      end
    end
  end
end
