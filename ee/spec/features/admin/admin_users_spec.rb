# frozen_string_literal: true

require 'spec_helper'

RSpec.describe "Admin::Users", :js, feature_category: :user_management do
  let_it_be(:user, freeze: false) { create(:omniauth_user, provider: 'twitter', extern_uid: '123456') }
  let_it_be(:current_user) { create(:admin) }

  before do
    sign_in(current_user)
    enable_admin_mode!(current_user)
  end

  describe 'GET /admin/users' do
    describe 'user stat cards' do
      before do
        visit admin_users_path
      end

      it "has 'users blocked pending approval' filter" do
        expect(page).to have_link(href: admin_users_path(filter: "blocked_pending_approval"))
      end

      it "has 'users with two factor disabled' filter" do
        expect(page).to have_link(href: admin_users_path(filter: "two_factor_disabled"))
      end

      it "has 'admin users' filter" do
        expect(page).to have_link(href: admin_users_path(filter: "admins"))
      end

      it 'does not render role promotions card' do
        expect(page).to have_no_link(href: admin_role_promotion_requests_path)
      end

      context 'when member promotion management is applicable' do
        let_it_be(:license) { create(:license, plan: License::ULTIMATE_PLAN) }

        before do
          allow(License).to receive(:current).and_return(license)
          stub_application_setting(enable_member_promotion_management: true)
          visit admin_users_path
        end

        it 'renders role promotions card' do
          expect(page).to have_link(href: admin_role_promotion_requests_path)
        end

        it "does not render 'admin users' card" do
          expect(page).to have_no_link(href: admin_users_path(filter: "admins"))
        end
      end
    end

    describe 'send emails to users' do
      context 'when `send_emails_from_admin_area` feature is enabled' do
        before do
          stub_licensed_features(send_emails_from_admin_area: true)
        end

        it "shows the 'Send email to users' link" do
          visit admin_users_path

          expect(page).to have_link(href: admin_email_path)
        end
      end

      context 'when `send_emails_from_admin_area` feature is disabled' do
        before do
          stub_licensed_features(send_emails_from_admin_area: false)
          stub_application_setting(usage_ping_enabled: false)
        end

        it "does not show the 'Send email to users' link" do
          visit admin_users_path

          expect(page).to have_no_link(href: admin_email_path)
        end
      end

      context 'when usage ping is enabled' do
        before do
          allow(License).to receive(:current).and_return(nil)
          stub_application_setting(usage_ping_enabled: true)
        end

        context 'when feature is activated' do
          before do
            stub_application_setting(usage_ping_features_enabled: true)
          end

          it "shows the 'Send email to users' link" do
            visit admin_users_path

            expect(page).to have_link(href: admin_email_path)
          end
        end

        context 'when feature is disabled' do
          before do
            stub_application_setting(usage_ping_features_enabled: false)
          end

          it "does not show the 'Send email to users' link" do
            visit admin_users_path

            expect(page).to have_no_link(href: admin_email_path)
          end
        end
      end
    end

    describe 'user permission export' do
      context 'when `export_user_permissions` feature is available through license' do
        before do
          stub_licensed_features(export_user_permissions: true)
        end

        it "shows the 'Export Permissions' link" do
          visit admin_users_path

          expect(page).to have_link(href: admin_user_permission_exports_path(format: :csv))
        end
      end

      context 'when `export_user_permissions` feature is disabled' do
        before do
          stub_licensed_features(export_user_permissions: false)
        end

        it "does not show the 'Export Permissions' link" do
          visit admin_users_path

          expect(page).to have_no_link(href: admin_user_permission_exports_path(format: :csv))
        end
      end

      context 'when `export_user_permissions` feature is available through usage ping features' do
        before do
          stub_usage_ping_features(true)
        end

        it "shows the 'Export Permissions' link" do
          visit admin_users_path

          expect(page).to have_link(href: admin_user_permission_exports_path(format: :csv))
        end
      end
    end
  end

  describe "GET /admin/users/:id" do
    describe 'Shared runners quota status' do
      before do
        user.namespace.update!(shared_runners_minutes_limit: 500)
      end

      context 'with projects with shared runners enabled' do
        before do
          create(:project, namespace: user.namespace, shared_runners_enabled: true)
        end

        it 'shows quota' do
          visit admin_users_path

          click_link user.name

          expect(page).to have_text('Compute quota: 0 / 500')
        end
      end

      context 'without projects with shared runners enabled' do
        before do
          create(:project, namespace: user.namespace, shared_runners_enabled: false)
        end

        it 'does not show quota' do
          visit admin_users_path

          click_link user.name

          expect(page).to have_no_text('Compute quota:')
        end
      end
    end
  end

  describe "GET /admin/users/:id/edit",
    quarantine: 'https://gitlab.com/gitlab-org/quality/test-failure-issues/-/issues/6959' do
    describe "Update user account type" do
      before do
        visit_edit_user(user.id)

        allow_next_instance_of(AuditorUserHelper) do |instance|
          allow(instance).to receive(:license_allows_auditor_user?).and_return(true)
        end
        choose "Auditor"
        click_button "Save changes"
      end

      it "changes account type to be auditor" do
        user.reload

        expect(user).not_to be_admin
        expect(user).to be_auditor
      end
    end

    describe 'Update shared runners quota' do
      let_it_be(:project) { create(:project, namespace: user.namespace, shared_runners_enabled: true) }

      it "shows page with new data" do
        visit_edit_user(user.id)
        fill_in "user_namespace_attributes_shared_runners_minutes_limit", with: "500"

        click_button "Save changes"

        expect(page).to have_text('Compute quota: 0 / 500')
      end
    end

    def visit_edit_user(user_id)
      visit admin_users_path

      page.within("[data-testid='user-actions-#{user_id}']") do
        click_link 'Edit'
      end
    end
  end

  describe 'show user keys for SSH and LDAP' do
    let_it_be(:key1) do
      create(:ldap_key, user: user, title: "LDAP Key1")
    end

    let_it_be(:key2) do
      create(:key, user: user, title: "ssh-rsa Key2")
    end

    it 'only shows the delete button for regular keys' do
      visit admin_users_path

      click_link user.name
      click_link 'SSH keys'

      # Check that the regular Key shows the delete icon and the LDAPKey does not

      # SSH key should be the first in the list
      within('.ssh-keys-list .key-list-item:nth-of-type(1)') do
        expect(page).to have_text(key2.title)
        expect(page).to have_css('[aria-label="Remove"]')
        expect(page).to have_no_text('Revoke')
      end

      # Next, LDAP key
      within('.ssh-keys-list .key-list-item:nth-of-type(2)') do
        expect(page).to have_text(key1.title)
        expect(page).to have_no_css('[aria-label="Remove"]')
        expect(page).to have_no_text('Revoke')
      end
    end
  end
end
