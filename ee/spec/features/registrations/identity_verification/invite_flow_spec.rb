# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Identity Verification', :with_trial_types, :js, :with_current_organization, feature_category: :instance_resiliency do
  include IdentityVerificationHelpers

  include_context 'with identity verification sign up'

  before do
    stub_saas_features(identity_verification: true)
    stub_application_setting_enum('email_confirmation_setting', 'hard')
    stub_application_setting(
      require_admin_approval_after_user_signup: false,
      arkose_labs_public_api_key: 'public_key',
      arkose_labs_private_api_key: 'private_key',
      telesign_customer_xid: 'customer_id',
      telesign_api_key: 'private_key'
    )
  end

  let(:user_email) { 'onboardinguser@example.com' }
  let(:new_user) { build(:user, email: user_email) }
  let(:user) { User.find_by_email(user_email) }

  describe 'Invite flow' do
    let(:invitation) { create(:group_member, :invited, :developer, invite_email: user_email) }

    before do
      visit invite_path(invitation.raw_invite_token, invite_type: ::Members::InviteMailer::INITIAL_INVITE)
    end

    context 'when Arkose is up' do
      %i[unavailable low].each do |risk|
        context "when the user is risk is #{risk}" do
          before do
            sign_up(flow: :invite, arkose: { risk: risk })
          end

          it 'does not verify the user and lands on group page' do
            expect(page).to have_current_path(group_path(invitation.group))
            expect(page).to have_content(
              "You have been granted access to the #{invitation.group.name} group with the following role: Developer."
            )
          end
        end
      end

      it_behaves_like 'registering a medium risk user with identity verification',
        flow: :invite, skip_email_validation: true

      context 'when user is high risk',
        quarantine: 'https://gitlab.com/gitlab-org/quality/test-failure-issues/-/issues/24096' do
        it_behaves_like 'registering a high risk user with identity verification',
          flow: :invite, skip_email_validation: true
      end

      context 'when invite is from a paid namespace', :saas do
        let(:ultimate_group) { create(:group_with_plan, plan: :ultimate_plan) }

        let(:invitation) do
          create(:group_member, :invited, :developer, invite_email: user_email, group: ultimate_group)
        end

        it 'does not require identity verification' do
          sign_up(flow: :invite, arkose: { risk: :medium })

          expect_to_see_dashboard_page
        end

        context 'when paid group is under OSS license' do
          let(:ultimate_group) { create(:group_with_plan, plan: :opensource_plan) }

          it_behaves_like 'registering a medium risk user with identity verification',
            flow: :invite, skip_email_validation: true
        end
      end
    end

    it_behaves_like 'allows the user to complete registration when Arkose is unavailable', flow: :invite
  end
end
