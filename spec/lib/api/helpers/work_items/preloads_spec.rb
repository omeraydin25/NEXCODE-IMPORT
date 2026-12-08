# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Helpers::WorkItems::Preloads, feature_category: :portfolio_management do
  # `freeze: false` is required in this spec: the bare helper instance is a non-AR subject that
  # cannot be deep-frozen. Do not convert it to `let_it_be_with_reload`/`refind`.
  let_it_be(:helper, freeze: false) { Class.new.include(API::Helpers).include(described_class).new }
  let_it_be(:user) { create(:user) }
  let_it_be(:work_item) { create(:work_item) }

  before do
    allow(helper).to receive(:current_user).and_return(user)
  end

  describe '#work_item_for!' do
    before_all do
      work_item.project.add_developer(user)
    end

    it 'scopes the finder to the parent and iid only, ignoring request filter params' do
      allow(helper).to receive(:params)
        .and_return({ state: 'closed', search: 'no-such-title', include_descendants: true })

      expect(::WorkItems::WorkItemsFinder).to receive(:new)
        .with(user, { project_id: work_item.project_id, iids: [work_item.iid] })
        .and_call_original

      expect(helper.work_item_for!(work_item.project, work_item.iid)).to eq(work_item)
    end

    it 'looks up a group work item without loading the group again' do
      group = create(:group, reporters: user)
      allow(helper).to receive(:not_found!)

      recorder = ActiveRecord::QueryRecorder.new { helper.work_item_for!(group, 1) }

      group_lookup = /FROM "namespaces" WHERE .*"namespaces"\."id" = #{group.id}\b/
      expect(recorder.log).not_to include(a_string_matching(group_lookup))
    end
  end

  describe '#preload_read_authorization', :request_store do
    let_it_be(:move_target) { create(:work_item) }
    let_it_be(:moved_work_item) { create(:work_item, moved_to: move_target) }

    it 'preloads the access to the work items and to the work items their response checks' do
      helper.preload_read_authorization([moved_work_item], [:moved_to_id], [])

      expect { [moved_work_item, move_target].each { |record| record.project.team.max_member_access(user.id) } }
        .not_to exceed_query_limit(0)
    end

    it 'preloads the access to the related work items only when asked to' do
      helper.preload_read_authorization([moved_work_item], [:moved_to_id], [], related_only: true)

      expect { move_target.project.team.max_member_access(user.id) }.not_to exceed_query_limit(0)
      expect { moved_work_item.project.team.max_member_access(user.id) }.to exceed_query_limit(0)
    end

    it 'does nothing without a current user' do
      allow(helper).to receive(:current_user).and_return(nil)

      expect { helper.preload_read_authorization([moved_work_item], [:moved_to_id], []) }
        .not_to exceed_query_limit(0)
    end

    it 'does nothing for a blank collection' do
      expect { helper.preload_read_authorization([], [:moved_to_id], []) }.not_to exceed_query_limit(0)
    end
  end

  describe '#read_authorization_subjects' do
    let_it_be_with_reload(:child) { create(:work_item, :task, project: work_item.project) }
    let_it_be(:move_target) { create(:work_item) }
    let_it_be(:duplicate_target) { create(:work_item) }
    let_it_be(:orphan) { create(:work_item, moved_to: move_target, duplicated_to: duplicate_target) }

    before_all do
      create(:parent_link, work_item: child, work_item_parent: work_item)
    end

    it 'returns the parents when the hierarchy feature was requested' do
      expect(helper.read_authorization_subjects([child, orphan], [], [:hierarchy])).to eq([work_item])
    end

    it 'returns the linked work items whose fields were requested' do
      expect(helper.read_authorization_subjects([child, orphan], [:moved_to_id], [])).to eq([move_target])
      expect(helper.read_authorization_subjects([orphan], [:duplicated_to_work_item_url], []))
        .to eq([duplicate_target])
    end

    it 'returns nothing when no feature or field renders another work item' do
      expect(helper.read_authorization_subjects([child, orphan], [:title], [:labels])).to be_empty
    end
  end

  describe '#resolve_namespace_resource_parent!' do
    let_it_be(:group) { create(:group, :private, developers: user) }
    let_it_be(:project) { create(:project, :private, group: group) }

    let(:helper) { Class.new.include(API::Helpers).include(described_class).new }

    before do
      allow(helper).to receive_messages(initial_current_user: user, authenticate_non_public?: false)
      allow(helper).to receive(:not_found!).and_raise('not found')
    end

    it 'resolves a project path to the project and sets it for the lazy project context' do
      expect(helper.resolve_namespace_resource_parent!(project.full_path)).to eq(project)
      expect(helper.instance_variable_get(:@project)).to eq(project)
    end

    it 'resolves a group path without setting a project' do
      expect(helper.resolve_namespace_resource_parent!(group.full_path)).to eq(group)
      expect(helper.instance_variable_get(:@project)).to be_nil
    end

    it 'does not set a project the user cannot read' do
      allow(helper).to receive(:current_user).and_return(create(:user))

      expect { helper.resolve_namespace_resource_parent!(project.full_path) }.to raise_error('not found')
      expect(helper.instance_variable_get(:@project)).to be_nil
    end
  end

  describe '#resolve_group_access!' do
    let_it_be(:public_group) { create(:group, :public) }
    let_it_be(:private_group) { create(:group, :private) }

    let(:helper) { Class.new.include(API::Helpers).include(described_class).new }

    before do
      allow(helper).to receive(:authenticate_non_public?).and_return(false)
      allow(helper).to receive(:unauthorized!).and_raise('unauthorized')
      allow(helper).to receive(:not_found!).and_raise('not found')
    end

    it 'returns a public group to a non-member and sets it for the lazy namespace context' do
      expect(helper.resolve_group_access!(public_group)).to eq(public_group)
      expect(helper.instance_variable_get(:@group)).to eq(public_group)
    end

    context 'when the user cannot read the group' do
      it 'returns not found but still sets the group for the lazy namespace context' do
        expect { helper.resolve_group_access!(private_group) }.to raise_error('not found')
        expect(helper.instance_variable_get(:@group)).to eq(private_group)
      end

      it 'returns unauthorized to anonymous users when the route requires authentication for non-public resources' do
        allow(helper).to receive_messages(current_user: nil, authenticate_non_public?: true)

        expect { helper.resolve_group_access!(private_group) }.to raise_error('unauthorized')
      end
    end
  end
end
