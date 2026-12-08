# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Groups::GroupMembersController, feature_category: :groups_and_projects do
  include ExternalAuthorizationServiceHelpers

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:group) { create(:group, :public, owners: user) }

  before do
    sign_in(user)
  end

  describe 'PUT update' do
    let_it_be_with_reload(:member) { create(:group_member, :guest, group: group) }
    let_it_be(:member_role) { create(:member_role, :guest, namespace: group) }

    let(:member_params) { { member_role_id: member_role.id } }
    let(:params) do
      { group_member: member_params, group_id: group, id: member }
    end

    subject(:update_member) { put :update, params: params, format: :json }

    context 'when assigning custom role to a user' do
      context 'when custom roles feature is enabled' do
        before do
          stub_licensed_features(custom_roles: true)
          stub_saas_features(gitlab_com_subscriptions: true)
        end

        it 'returns success' do
          update_member

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'assigns the member role' do
          expect { update_member }.to change { member.reload.member_role }.from(nil).to(member_role)
        end
      end

      context 'when custom roles feature is disabled' do
        before do
          stub_licensed_features(custom_roles: false)
        end

        it 'returns success' do
          update_member

          expect(response).to have_gitlab_http_status(:ok)
        end

        it 'does not assign the member role' do
          expect { update_member }.not_to change { member.reload.member_role }
        end
      end
    end

    context 'when promotion management is enabled' do
      let(:requester) { create(:group_member, :guest, group: group) }
      let(:requester2) { create(:group_member, :guest, group: group) }

      let(:params) do
        {
          group_member: { access_level: Gitlab::Access::MAINTAINER },
          group_id: group,
          id: requester
        }
      end

      it_behaves_like 'member promotion management'
    end
  end

  describe 'GET #index' do
    context 'with members, invites and requests queries' do
      render_views

      let!(:invited) { create(:group_member, :invited, :developer, group: group) }
      let!(:requested) { create(:group_member, :access_request, group: group) }

      it 'records queries', :request_store, :use_sql_query_cache do
        get :index, params: { group_id: group }

        control = ActiveRecord::QueryRecorder.new(skip_cached: false) { get :index, params: { group_id: group } }
        create_list(:group_member, 5, group: group, created_by: user)
        create_list(:group_member, 5, :invited, group: group, created_by: user)
        create_list(:group_member, 5, :access_request, group: group)

        # locally 39 vs 43 GDK vs 48 CI
        unresolved_n_plus_ones = 4 # still have a few queries created by can_update/can_remove that could be reduced
        multiple_members_threshold = 5 # GDK vs CI difference

        expect do
          get :index, params: { group_id: group.reload }
        end.not_to exceed_all_query_limit(control).with_threshold(multiple_members_threshold + unresolved_n_plus_ones)
      end

      it 'avoids extra group_link database queries utilizing pre-loading' do
        control = ActiveRecord::QueryRecorder.new { get :index, params: { group_id: group } }
        count_queries = control.occurrences_by_line_method.first[1][:occurrences].any? { |i| i.include?('SELECT 1 AS one FROM "group_group_links" WHERE "group_group_links"') }

        expect(count_queries).to be(false)
      end
    end

    context 'when searching invited members' do
      let_it_be(:awaiting_user) { create(:user, name: 'Pending Person', username: 'pending_person') }
      let_it_be(:awaiting_member) { create(:group_member, :awaiting, user: awaiting_user, group: group) }
      let_it_be(:invited_member) { create(:group_member, :invited, group: group, invite_email: 'invited@example.com') }

      def search_invited(query)
        get :index, params: { group_id: group, search_invited: query }

        assigns(:invited_members).map(&:id)
      end

      it 'lists both awaiting and invited members without a search' do
        get :index, params: { group_id: group }

        expect(assigns(:invited_members).map(&:id)).to contain_exactly(awaiting_member.id, invited_member.id)
      end

      it 'finds an awaiting member by partial name' do
        expect(search_invited('Pend')).to contain_exactly(awaiting_member.id)
      end

      it 'finds an awaiting member by username' do
        expect(search_invited('pending_person')).to contain_exactly(awaiting_member.id)
      end

      it 'finds an awaiting member by public email' do
        public_user = create(:user, :public_email)
        public_member = create(:group_member, :awaiting, user: public_user, group: group)

        expect(search_invited(public_user.public_email)).to contain_exactly(public_member.id)
      end

      it 'finds an invited member by invite email' do
        expect(search_invited('invited@example')).to contain_exactly(invited_member.id)
      end

      it 'returns nothing when no member matches' do
        expect(search_invited('nobody')).to be_empty
      end

      it 'does not find an awaiting member by a private email' do
        expect(search_invited(awaiting_user.email)).to be_empty
      end

      it 'does not include active members that match the search' do
        create(:group_member, group: group, user: create(:user, name: 'Pending Active'))

        expect(search_invited('Pend')).to contain_exactly(awaiting_member.id)
      end

      context 'with an awaiting enterprise user' do
        let_it_be(:sub_group) { create(:group, parent: group) }
        let_it_be(:enterprise_user) do
          create(:enterprise_user, enterprise_group: group, email: 'work.person@company.example')
        end

        let_it_be(:enterprise_member) { create(:group_member, :awaiting, user: enterprise_user, group: group) }
        let_it_be(:sub_group_enterprise_member) do
          create(:group_member, :awaiting, user: enterprise_user, group: sub_group)
        end

        def search_sub_group_invited(query)
          get :index, params: { group_id: sub_group, search_invited: query }

          assigns(:invited_members).map(&:id)
        end

        context 'when domain verification is available', :saas do
          before do
            stub_licensed_features(domain_verification: true)
          end

          it 'finds the member by their private email' do
            expect(search_invited('work.person@company.example')).to contain_exactly(enterprise_member.id)
          end

          it 'finds an awaiting enterprise member of a shared group by their private email' do
            shared_with_group = create(:group)
            shared_user = create(:enterprise_user, enterprise_group: group, email: 'shared.person@company.example')
            shared_member = create(:group_member, :awaiting, user: shared_user, group: shared_with_group)
            create(:group_group_link, shared_group: group, shared_with_group: shared_with_group)

            get :index, params: { group_id: group }
            expect(assigns(:invited_members).map(&:id)).to include(shared_member.id)

            expect(search_invited('shared.person@company.example')).to contain_exactly(shared_member.id)
          end

          it 'does not include an active enterprise member with a matching email' do
            active_user = create(:enterprise_user, enterprise_group: group, email: 'active.person@company.example')
            create(:group_member, :developer, user: active_user, group: group)

            expect(search_invited('active.person@company.example')).to be_empty
          end

          it 'finds the member on a subgroup when the user can read emails in the top-level group' do
            expect(search_sub_group_invited('work.person@company.example'))
              .to contain_exactly(sub_group_enterprise_member.id)
          end

          it 'does not find the member when the user cannot read emails in the top-level group' do
            sub_group_owner = create(:user)
            sub_group.add_owner(sub_group_owner)
            sign_in(sub_group_owner)

            expect(search_sub_group_invited('work.person@company.example')).to be_empty
          end
        end

        context 'when domain verification is not available' do
          it 'does not find the member by their private email' do
            expect(search_invited('work.person@company.example')).to be_empty
          end
        end
      end
    end

    context 'when querying customizable roles' do
      let_it_be_with_reload(:root_group) { create(:group) }
      let_it_be_with_reload(:sub_group) { create(:group, parent: root_group) }
      let_it_be_with_reload(:sub_2_group) { create(:group, parent: sub_group) }
      let_it_be_with_reload(:sub_3_group) { create(:group, parent: sub_2_group) }

      before do
        sign_in(user)
      end

      context 'when there is no customizable role' do
        it 'returns no membership' do
          user = create(:user)

          create(:group_member, user: user, group: sub_2_group, access_level: Gitlab::Access::OWNER)
          create(:group_member, user: user, group: sub_group, access_level: Gitlab::Access::MAINTAINER)
          create(:group_member, user: user, group: root_group, access_level: Gitlab::Access::DEVELOPER)

          get :index, params: { group_id: sub_3_group }

          expect(assigns(:memberships_with_custom_role)).to be_empty
        end
      end

      context 'when there are customizable roles defined' do
        let_it_be(:member_user) { create(:user) }
        let_it_be(:sub_group_membership) do
          create(:group_member, {
            user: member_user,
            group: sub_group,
            access_level: Gitlab::Access::MAINTAINER,
            member_role: create(:member_role, :maintainer, namespace: root_group)
          })
        end

        let_it_be(:custom_maintainer_role) { create(:member_role, :maintainer, namespace: root_group) }

        let_it_be(:sub_2_group_membership) do
          create(:group_member, { user: member_user,
                                  group: sub_2_group,
                                  access_level: Gitlab::Access::MAINTAINER,
                                  member_role: custom_maintainer_role })
        end

        let_it_be(:invited_membership) do
          create(:group_member, :invited, { user: member_user,
                                            group: sub_3_group,
                                            access_level: Gitlab::Access::MAINTAINER,
                                            member_role: custom_maintainer_role })
        end

        it 'queries all customizable role of a user' do
          create(:group_member, user: member_user, group: root_group, access_level: Gitlab::Access::DEVELOPER)

          get :index, params: { group_id: sub_3_group }

          expect(assigns(:memberships_with_custom_role).map(&:id))
            .to(contain_exactly(sub_group_membership.id, sub_2_group_membership.id))
        end
      end
    end
  end

  describe 'DELETE #leave' do
    context 'when member is not an owner' do
      it 'creates an audit event' do
        developer = create(:user)
        group.add_developer(developer)
        sign_in(developer)

        expect { delete :leave, params: { group_id: group } }.to change { AuditEventReader.count }.by(1)
      end
    end

    context 'when member is an owner' do
      it 'does not create an audit event' do
        expect { delete :leave, params: { group_id: group } }.not_to change { AuditEventReader.count }
      end
    end

    context 'when member requested access' do
      it 'creates an audit event' do
        requester = create(:user)
        group.request_access(requester)
        sign_in(requester)

        expect { delete :leave, params: { group_id: group } }.to change { AuditEventReader.count }.by(1)
      end
    end
  end

  context 'with external authorization enabled' do
    before do
      enable_external_authorization_service_check
    end

    describe 'POST #override' do
      let_it_be(:group) { create(:group_with_ldap_group_link, owners: user) }
      let_it_be(:membership) { create(:group_member, group: group) }

      before do
        allow(Ability).to receive(:allowed?).and_call_original
        allow(Ability).to receive(:allowed?).with(user, :override_group_member, membership).and_return(true)
      end

      it 'is successful' do
        post :override, params: {
          group_id: group,
          id: membership,
          group_member: { override: true }
        }, format: :js

        expect(response).to have_gitlab_http_status(:ok)
      end

      context 'when user has minimal access' do
        let_it_be(:membership) { create(:group_member, :minimal_access, source: group, user: create(:user)) }

        it 'is not successful' do
          post :override, params: {
            group_id: group,
            id: membership,
            group_member: { override: true }
          }, format: :js

          expect(response).to have_gitlab_http_status(:not_found)
        end

        context 'when minimal_access_role feature is available' do
          before do
            stub_licensed_features(minimal_access_role: true)
          end

          it 'is successful' do
            post :override, params: {
              group_id: group,
              id: membership,
              group_member: { override: true }
            }, format: :js

            expect(response).to have_gitlab_http_status(:ok)
          end
        end
      end
    end
  end

  describe 'POST request_access' do
    before do
      create(:allowed_email_domain, group: group)
      sign_in(requesting_user)
    end

    shared_examples_for 'creates a new access request' do
      it 'creates a new access request to the group' do
        post :request_access, params: { group_id: group }

        expect(controller).to set_flash.to 'Your request for access has been queued for review.'
        expect(response).to redirect_to(group_path(group))
        expect(group.requesters.exists?(user_id: requesting_user)).to be_truthy
        expect(group).not_to have_user(requesting_user)
      end
    end

    shared_examples_for 'creates access request for a verified user with email belonging to the allowed domain' do
      context 'for a user with a verified email belonging to the allowed domain' do
        let(:email) { 'verified@gitlab.com' }
        let(:requesting_user) { create(:user, email: email, confirmed_at: Time.current) }

        it_behaves_like 'creates a new access request'
      end
    end

    context 'when users with unconfirmed emails are allowed to log-in' do
      before do
        stub_application_setting_enum('email_confirmation_setting', 'soft')
      end

      context 'when group has email domain feature enabled' do
        before do
          stub_licensed_features(group_allowed_email_domains: true)
        end

        context 'for a user with an un-verified email belonging to the allowed domain' do
          let(:email) { 'unverified@gitlab.com' }
          let(:requesting_user) { create(:user, email: email, confirmed_at: nil) }

          it 'does not create a new access request' do
            post :request_access, params: { group_id: group }

            expect(controller).to set_flash.to "Your request for access could not be processed: "\
              "The member's email address is not verified."
            expect(response).to redirect_to(group_path(group))
            expect(group.requesters.exists?(user_id: requesting_user)).to be_falsey
            expect(group).not_to have_user(requesting_user)
          end
        end

        it_behaves_like 'creates access request for a verified user with email belonging to the allowed domain'
      end

      context 'when group has email domain feature disabled' do
        let_it_be(:email) { 'unverified@gitlab.com' }
        let_it_be(:requesting_user) { create(:user, email: email, confirmed_at: nil) }

        before do
          stub_licensed_features(group_allowed_email_domains: false)
        end

        context 'for a user with an un-verified email belonging to the allowed domain' do
          it_behaves_like 'creates a new access request'
        end

        context 'for a user with an un-verified email belonging to a domain different from the allowed domain' do
          let(:email) { 'unverified@gmail.com' }

          it_behaves_like 'creates a new access request'
        end

        it_behaves_like 'creates access request for a verified user with email belonging to the allowed domain'
      end
    end

    context 'when users with unconfirmed emails are not allowed to log-in' do
      before do
        stub_application_setting_enum('email_confirmation_setting', 'hard')
      end

      shared_examples_for 'does not create a new access request due to user pending confirmation' do
        it 'does not create a new access request due to user pending confirmation' do
          post :request_access, params: { group_id: group }

          expect(response).to redirect_to(new_user_session_path)
          expect(controller).to set_flash.to I18n.t('devise.failure.unconfirmed')
          expect(group.requesters.exists?(user_id: requesting_user)).to be_falsey
          expect(group).not_to have_user(requesting_user)
        end
      end

      context 'when group has email domain feature enabled' do
        before do
          stub_licensed_features(group_allowed_email_domains: true)
        end

        context 'for a user with an un-verified email belonging to the allowed domain' do
          let(:email) { 'unverified@gitlab.com' }
          let(:requesting_user) { create(:user, email: email, confirmed_at: nil) }

          it_behaves_like 'does not create a new access request due to user pending confirmation'
        end

        it_behaves_like 'creates access request for a verified user with email belonging to the allowed domain'
      end

      context 'when group has email domain feature disabled' do
        let_it_be(:email) { 'unverified@gitlab.com' }
        let_it_be(:requesting_user) { create(:user, email: email, confirmed_at: nil) }

        before do
          stub_licensed_features(group_allowed_email_domains: false)
        end

        context 'for a user with an un-verified email belonging to the allowed domain' do
          it_behaves_like 'does not create a new access request due to user pending confirmation'
        end

        context 'for a user with an un-verified email belonging to a domain different from the allowed domain' do
          let(:email) { 'unverified@gmail.com' }

          it_behaves_like 'does not create a new access request due to user pending confirmation'
        end

        it_behaves_like 'creates access request for a verified user with email belonging to the allowed domain'
      end
    end
  end

  describe 'GET #export_csv' do
    context 'when feature is unlicensed' do
      before do
        stub_licensed_features(export_user_permissions: false)
      end

      it 'responds with :not_found' do
        get :export_csv, params: { group_id: group.id }

        expect(response).to have_gitlab_http_status(:not_found)
      end
    end

    context 'when feature is licensed' do
      before do
        stub_licensed_features(export_user_permissions: true)
      end

      it 'enqueues a worker job' do
        expect(::Groups::ExportMembershipsWorker).to receive(:perform_async).once

        get :export_csv, params: { group_id: group }
      end

      context 'when current user is a group maintainer' do
        let_it_be(:maintainer) { create(:user) }

        before do
          group.add_member(maintainer, Gitlab::Access::MAINTAINER)
        end

        it 'returns a 404' do
          get :export_csv, params: { group_id: group.id }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when current user is a group developer' do
        let_it_be(:maintainer) { create(:user) }

        before do
          group.add_member(maintainer, Gitlab::Access::DEVELOPER)
        end

        it 'returns a 404' do
          get :export_csv, params: { group_id: group.id }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end

      context 'when current user is a group guest' do
        let_it_be(:maintainer) { create(:user) }

        before do
          group.add_member(maintainer, Gitlab::Access::GUEST)
        end

        it 'returns a 404' do
          get :export_csv, params: { group_id: group.id }

          expect(response).to have_gitlab_http_status(:not_found)
        end
      end
    end

    context 'when feature is enabled through usage ping features' do
      before do
        stub_usage_ping_features(true)
      end

      it 'enqueues a worker job' do
        expect(::Groups::ExportMembershipsWorker).to receive(:perform_async).once

        get :export_csv, params: { group_id: group }
      end
    end
  end

  describe 'POST #resend_invite' do
    context 'when user has minimal access' do
      let_it_be(:membership) { create(:group_member, :minimal_access, source: group, user: create(:user)) }

      it 'is not successful' do
        post :resend_invite, params: { group_id: group, id: membership }

        expect(response).to have_gitlab_http_status(:not_found)
      end

      context 'when minimal_access_role feature is available' do
        before do
          stub_licensed_features(minimal_access_role: true)
        end

        it 'is successful' do
          post :resend_invite, params: { group_id: group, id: membership }

          expect(response).to have_gitlab_http_status(:found)
        end
      end
    end
  end
end
