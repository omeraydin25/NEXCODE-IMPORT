# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Admin::GroupsController, :enable_admin_mode, feature_category: :groups_and_projects do
  let_it_be(:admin) { create(:admin) }
  let_it_be_with_reload(:group) { create(:group) }

  before do
    sign_in(admin)
  end

  describe 'GET /admin/groups' do
    subject(:get_index) { get admin_groups_path }

    it 'pushes gitlabComSubscriptions SaaS feature to the frontend' do
      get_index

      expect(response.body).to have_pushed_saas_features(gitlabComSubscriptions: false)
    end

    it_behaves_like 'pushes saas feature in request', :group_project_permanent_deletion_confirmation
    it_behaves_like 'pushes dedicated feature in request', :group_project_permanent_deletion_confirmation
  end

  describe 'POST /admin/groups/:id/reset_runners_minutes', feature_category: :hosted_runners do
    subject(:post_reset_runners_minutes) { post admin_group_reset_runners_minutes_path(group) }

    before do
      allow_next_instance_of(Ci::Minutes::ResetUsageService) do |instance|
        allow(instance).to receive(:execute).and_return(clear_runners_minutes_service_result)
      end
    end

    context 'when the reset is successful' do
      let(:clear_runners_minutes_service_result) { true }

      it 'redirects to group path' do
        post_reset_runners_minutes

        expect(response).to redirect_to(admin_group_path(group))
        expect(flash[:notice]).to be_present
      end
    end
  end

  describe 'POST /admin/groups', feature_category: :continuous_integration do
    subject(:post_request) { post admin_groups_path, params: { group: params } }

    context 'when repository size limit is provided' do
      let(:params) { { path: 'test', name: 'test', repository_size_limit: '5000' } }

      it 'creates a group with a correct repository limit' do
        expect { post_request }.to change { Group.count }.by(1)

        expect(Group.last.repository_size_limit).to eq(5000.megabytes)
      end
    end
  end

  describe 'PUT /admin/groups/:id', feature_category: :continuous_integration do
    it 'converts the user entered MiB value into bytes' do
      put admin_group_path(group), params: { group: { repository_size_limit: '5000' } }

      expect(flash[:notice]).to eq(_('Group was successfully updated.'))
      expect(response).to redirect_to(admin_group_path(group))
      expect(group.reload.repository_size_limit).to eq(5000.megabytes)
    end

    context 'with subscription plan params', :saas do
      let_it_be(:premium_plan) { ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'premium') }
      let_it_be(:ultimate_plan) { ::GitlabSubscriptions::SystemDefined::Plan.find_by(name: 'ultimate') }

      it 'updates the plan through hosted_plan_name_uid' do
        subscription = create(:gitlab_subscription, namespace: group, hosted_plan: ultimate_plan)

        put admin_group_path(group), params: {
          group: {
            gitlab_subscription_attributes: {
              hosted_plan_name_uid: premium_plan.plan_name_uid_before_type_cast
            }
          }
        }

        expect(subscription.reload.hosted_plan).to eq(premium_plan)
      end
    end
  end
end
