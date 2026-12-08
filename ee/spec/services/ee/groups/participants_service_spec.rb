# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::ParticipantsService, feature_category: :groups_and_projects do
  let(:group) { create(:group, avatar: fixture_file_upload('spec/fixtures/dk.png')) }
  let(:user) { create(:user) }
  let(:epic) { create(:epic, group: group, author: user) }

  before do
    create(:group_member, group: group, user: user)
  end

  def user_to_autocompletable(user)
    {
      type: user.class.name,
      username: user.username,
      name: user.name,
      avatar_url: user.avatar_url,
      availability: user&.status&.availability,
      composite_identity_enforced: user.composite_identity_enforced
    }
  end

  describe '#execute' do
    it 'adds the owner to the list' do
      result = described_class.new(group, user).execute(epic).first
      filtered_values = result.slice(:type, :name, :username, :avatar_url, :availability, :composite_identity_enforced)

      expect(filtered_values).to eq(user_to_autocompletable(user))
    end

    it 'lists an AI service account assignee that can read the group work item' do
      stub_licensed_features(epics: true)
      allow_next_instance_of(::Ai::UsageQuotaService) do |quota_service|
        allow(quota_service).to receive(:execute).and_return(ServiceResponse.success)
      end
      ai_account = create(:user, :ai_service_account, username: 'zzz_ai_account', guest_of: group)
      create(:user, username: 'aaa_member', guest_of: group)
      work_item = create(:work_item, :epic, namespace: group, author: user, assignees: [ai_account])

      usernames = described_class.new(group, user).execute(work_item).pluck(:username)

      expect(usernames.first(2)).to eq([user.username, ai_account.username])
    end
  end

  describe '#participants_in_noteable' do
    let(:other_users) do
      Array.new(5) do
        other_user = create(:user)
        create(:group_member, group: group, user: other_user)
        other_user
      end
    end

    before do
      create(:note, author: user, project: nil, noteable: epic, note: other_users.map(&:to_reference).join(' '))
    end

    it 'returns all participants' do
      service = described_class.new(group, user)
      service.instance_variable_set(:@noteable, epic)
      result = service.execute(epic)

      expected_users = (other_users + [user]).map { |user| user_to_autocompletable(user) }
      got = result.map do |r|
        r.slice(:type, :name, :username, :avatar_url, :availability, :composite_identity_enforced)
      end

      expect(got).to include(*expected_users)
    end
  end

  describe '#group_members' do
    let(:parent_group) { create(:group) }
    let(:group) { create(:group, parent: parent_group) }
    let(:subgroup) { create(:group_with_members, parent: group) }
    let(:subproject) { create(:project, group: subgroup) }
    let(:epic) { create(:epic, group: group, author: user) }

    it 'returns all members in parent groups, sub-groups, and sub-projects' do
      parent_group.add_developer(create(:user))
      subgroup.add_developer(create(:user))
      subproject.add_developer(create(:user))

      service = described_class.new(group, user)
      service.instance_variable_set(:@noteable, epic)
      result = service.execute(epic)

      group_hierarchy_users = group.self_and_hierarchy.flat_map(&:group_members).map(&:user)
      expected_users = (group_hierarchy_users + subproject.users)
        .map { |user| user_to_autocompletable(user) }

      got = result.map do |r|
        r.slice(:type, :name, :username, :avatar_url, :availability, :composite_identity_enforced)
      end

      expect(expected_users.count).to eq(5)
      expect(got).to include(*expected_users)
    end
  end

  describe 'Code Review flow service account' do
    let(:project) { create(:project, group: group) }
    let(:code_review_account) { create(:composite_identity_service_account_for_project, project: project) }

    before do
      code_review_item = create(:ai_catalog_item, :flow, :public, organization: group.organization,
        foundational_flow_reference: ::Ai::Catalog::FoundationalFlow.code_review_v1.foundational_flow_reference)
      create(:ai_catalog_item_consumer, group: group, item: code_review_item, service_account: code_review_account)
    end

    it 'is not suggested' do
      result = described_class.new(group, user).execute(epic)

      expect(result).not_to include(a_hash_including(username: code_review_account.username))
    end

    it 'suggests no group members when the service has no group' do
      result = described_class.new(nil, user).execute(nil)

      expect(result).not_to include(a_hash_including(type: 'User'))
    end
  end

  describe 'group items' do
    subject(:group_items) { described_class.new(group, user).execute(epic).select { |hash| hash[:type].eql?('Group') } }

    describe 'avatar_url' do
      it 'returns a URL for the avatar' do
        expect(group_items.size).to eq 1
        expect(group_items.first[:avatar_url]).to eq(group.avatar_path)
      end

      it 'returns a relative URL for the avatar' do
        stub_config_setting(relative_url_root: '/gitlab')
        stub_config_setting(url: Settings.send(:build_gitlab_url))

        expect(group_items.size).to eq 1
        expect(group_items.first[:avatar_url]).to eq(group.avatar_path)
      end
    end
  end
end
