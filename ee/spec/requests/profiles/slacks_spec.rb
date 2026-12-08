# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Profiles::Slacks', feature_category: :integrations do
  let_it_be(:user) { create(:user) }
  let_it_be(:owned_group) { create(:group, owners: user) }
  let_it_be(:other_owned_group) { create(:group, owners: user) }
  let_it_be(:subgroup) { create(:group, parent: owned_group, owners: user) }
  let_it_be(:maintained_group) { create(:group, maintainers: user) }
  let_it_be(:archived_group) { create(:group, :archived, owners: user) }
  let_it_be(:group_pending_deletion) { create(:group_with_deletion_schedule, owners: user) }

  before do
    stub_application_setting(instance_level_ai_beta_features_enabled: false)
    sign_in(user)
  end

  def data_attribute(name)
    Nokogiri::HTML(response.body).at_css('.js-gitlab-slack-application')["data-#{name}"]
  end

  def offered_group_ids
    Gitlab::Json::SafeParser.parse(data_attribute('groups')).pluck('id')
  end

  describe 'GET /-/profile/slack/edit' do
    it 'offers the active top-level groups the user owns' do
      get edit_profile_slack_path

      expect(offered_group_ids).to contain_exactly(owned_group.id, other_owned_group.id)
    end

    context 'with groups that already have the GitLab for Slack app' do
      let_it_be(:installed_group) { create(:group, owners: user) }
      let_it_be(:inheriting_group) { create(:group, owners: user) }
      let_it_be(:inactive_group) { create(:group, owners: user) }

      before_all do
        instance_integration = create(:slack_integration, :instance, organization: owned_group.organization).integration
        create(:slack_integration, :group, group: installed_group)
        create(:slack_integration, :group, group: inheriting_group).integration
          .update!(inherit_from_id: instance_integration.id)
        create(:slack_integration, :group, group: inactive_group).integration.update!(active: false)
      end

      it 'leaves out those with an install, of their own or inherited, because an install here would replace it' do
        get edit_profile_slack_path

        expect(offered_group_ids).to contain_exactly(owned_group.id, other_owned_group.id, inactive_group.id)
      end

      it 'refuses to link one in slack_link' do
        get slack_link_profile_slack_path, params: { group_id: installed_group.id }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    it 'offers at most MAX_INSTALLABLE_GROUPS groups, by name' do
      stub_const('EE::Profiles::SlacksController::MAX_INSTALLABLE_GROUPS', 1)

      get edit_profile_slack_path

      expect(offered_group_ids).to eq([[owned_group, other_owned_group].min_by { |g| g.name.downcase }.id])
    end

    it 'offers no groups with the feature flag off' do
      stub_feature_flags(slack_duo_group: false)

      get edit_profile_slack_path

      expect(offered_group_ids).to be_empty
    end

    it 'does not load the owned groups with the feature flag off' do
      stub_feature_flags(slack_duo_group: false)

      expect { get edit_profile_slack_path }
        .not_to make_queries_matching(/"members"\."access_level" = 50 AND "namespaces"\."parent_id" IS NULL/)
    end

    it 'offers only the groups the feature flag is on for, like the claim on install' do
      stub_feature_flags(slack_duo_group: owned_group)

      get edit_profile_slack_path

      expect(offered_group_ids).to contain_exactly(owned_group.id)
    end

    it 'offers no groups with the feature flag on for the instance only' do
      stub_feature_flags(slack_duo_group: Feature::FlipperGitlabInstance.new)

      get edit_profile_slack_path

      expect(offered_group_ids).to be_empty
    end

    context 'on GitLab.com with experiment and beta features off in both groups' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
        NamespaceSetting.where(namespace_id: owned_group.id).update_all(experiment_features_enabled: false)
        NamespaceSetting.where(namespace_id: other_owned_group.id).update_all(experiment_features_enabled: false)
      end

      it 'offers both groups when slack_duo_group is enabled' do
        get edit_profile_slack_path

        expect(offered_group_ids).to contain_exactly(owned_group.id, other_owned_group.id)
      end

      it 'checks each group without a query per group' do
        get edit_profile_slack_path # warm up one-off queries
        control = ActiveRecord::QueryRecorder.new { get edit_profile_slack_path }

        create(:group, owners: user).namespace_settings.update_column(:experiment_features_enabled, false)

        expect { get edit_profile_slack_path }.not_to exceed_query_limit(control)
        expect(offered_group_ids.size).to eq(3)
      end

      it 'links a group with experiment features off in slack_link' do
        get slack_link_profile_slack_path, params: { group_id: other_owned_group.id }

        expect(response).to have_gitlab_http_status(:ok)
      end

      it 'offers only the group whose rollout flag is on' do
        stub_feature_flags(slack_duo_group: owned_group)

        get edit_profile_slack_path

        expect(offered_group_ids).to contain_exactly(owned_group.id)
      end

      it 'does not link a group whose rollout flag is off' do
        stub_feature_flags(slack_duo_group: owned_group)

        get slack_link_profile_slack_path, params: { group_id: other_owned_group.id }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'with a workspace installed for the instance' do
      before_all do
        create(:slack_integration, :instance, organization: owned_group.organization, team_name: 'Everyone')
      end

      it 'names it, without the Admin area link for a user who is not an administrator' do
        get edit_profile_slack_path

        expect(Gitlab::Json::SafeParser.parse(data_attribute('instance-workspace')))
          .to eq('name' => 'Everyone', 'admin_path' => nil)
      end

      context 'when signed out' do
        before do
          sign_out(user)
        end

        it 'asks to sign in, without naming the workspace or offering groups' do
          get edit_profile_slack_path

          expect(response).to have_gitlab_http_status(:ok)
          expect(data_attribute('is-signed-in')).to eq('false')
          expect(data_attribute('instance-workspace')).to be_nil
          expect(offered_group_ids).to be_empty
        end
      end
    end
  end

  describe 'GET /-/profile/slack/slack_link' do
    it 'links installing on a group the user owns' do
      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:ok)
      expect(Gitlab::Json::SafeParser.parse(response.body)['add_to_slack_link'])
        .to include(CGI.escape(slack_auth_group_settings_slack_url(owned_group)))
    end

    it 'looks up the group by id instead of loading every group the user owns' do
      expect { get slack_link_profile_slack_path, params: { group_id: owned_group.id } }
        .to make_queries_matching(/"namespaces"\."id" = #{owned_group.id} ORDER BY "namespaces"\."id" ASC LIMIT 1/)
    end

    it 'links a group past the limit of the page' do
      stub_const('EE::Profiles::SlacksController::MAX_INSTALLABLE_GROUPS', 1)
      last_group = [owned_group, other_owned_group].max_by { |g| g.name.downcase }

      get slack_link_profile_slack_path, params: { group_id: last_group.id }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'refuses a group when signed out' do
      sign_out(user)

      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'links a group on GitLab.com with experiment features off and the rollout flag on' do
      stub_saas_features(gitlab_com_subscriptions: true)
      NamespaceSetting.where(namespace_id: owned_group.id).update_all(experiment_features_enabled: false)

      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'refuses a group the user does not own' do
      get slack_link_profile_slack_path, params: { group_id: maintained_group.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses a subgroup, because only top-level groups can run GitLab Duo' do
      get slack_link_profile_slack_path, params: { group_id: subgroup.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses an archived group, because GitLab Duo cannot run there' do
      get slack_link_profile_slack_path, params: { group_id: archived_group.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses a group scheduled for deletion, because GitLab Duo cannot run there' do
      get slack_link_profile_slack_path, params: { group_id: group_pending_deletion.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'refuses a group with the feature flag off' do
      stub_feature_flags(slack_duo_group: false)

      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end

    it 'links a group the feature flag is on for' do
      stub_feature_flags(slack_duo_group: owned_group)

      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:ok)
    end

    it 'refuses a group the feature flag is not on for' do
      stub_feature_flags(slack_duo_group: other_owned_group)

      get slack_link_profile_slack_path, params: { group_id: owned_group.id }

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end
end
