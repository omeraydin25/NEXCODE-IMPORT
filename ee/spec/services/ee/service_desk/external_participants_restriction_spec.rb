# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ServiceDesk::ExternalParticipantsRestriction, :saas_gitlab_com_subscriptions,
  feature_category: :service_desk do
  shared_examples 'requires identity verification to add external participants' do
    let(:identity_verified) { false }

    before do
      stub_saas_features(identity_verification: true)
      allow(user).to receive(:identity_verified?).and_return(identity_verified)
    end

    context 'when the user is not identity verified' do
      it 'refuses, points to identity verification and leaves the target unchanged', :aggregate_failures do
        response = nil

        expect { response = service.execute }.not_to change { target_state }

        expect(response).to be_error
        expect(response.reason).to eq(:identity_verification_required)
        expect(response.message).to include(Gitlab::Routing.url_helpers.identity_verification_url)
      end

      context 'when the user lacks permission' do
        before do
          project.team.truncate
        end

        it 'reports the missing permission instead', :aggregate_failures do
          response = service.execute

          expect(response).to be_error
          expect(response.reason).not_to eq(:identity_verification_required)
        end
      end

      context 'when the feature flag is disabled' do
        before do
          stub_feature_flags(service_desk_external_participants_identity_verification: false)
        end

        it 'proceeds' do
          expect(service.execute).to be_success
        end
      end

      context 'when the root namespace has a paid plan' do
        let(:plan) { :ultimate_plan }

        it 'proceeds' do
          expect(service.execute).to be_success
        end
      end
    end

    context 'when the user is identity verified' do
      let(:identity_verified) { true }

      it 'proceeds' do
        expect(service.execute).to be_success
      end
    end
  end

  let(:plan) { :free_plan }
  let(:group) { create(:group_with_plan, plan: plan) }
  let(:project) { create(:project, :private, group: group) }
  let(:grandfathered_before) { Users::IdentityVerification::AuthorizeExternalParticipants::GRANDFATHERED_BEFORE }
  let(:user) { create(:user, created_at: grandfathered_before + 1.day) }

  before do
    project.add_reporter(user)
    allow(::ServiceDesk).to receive(:enabled?).with(project).and_return(true)
  end

  context 'with Issues::ConvertToTicketService' do
    let(:work_item) { create(:work_item, :issue, project: project) }
    let(:service) { Issues::ConvertToTicketService.new(target: work_item, current_user: user, email: 'user@example.com') }

    it_behaves_like 'requires identity verification to add external participants' do
      def target_state
        work_item.reload
        [work_item.work_item_type.base_type, work_item.issue_email_participants.count]
      end
    end
  end

  context 'with IssueEmailParticipants::CreateService' do
    let(:issue) { create(:issue, project: project) }
    let(:service) do
      IssueEmailParticipants::CreateService.new(target: issue, current_user: user, emails: ['user@example.com'])
    end

    it_behaves_like 'requires identity verification to add external participants' do
      def target_state
        issue.reload.issue_email_participants.count
      end
    end

    context 'when the current user is the Support Bot' do
      let(:support_bot) { Users::Internal.in_organization(project.organization_id).support_bot }
      let(:service) do
        IssueEmailParticipants::CreateService.new(target: issue, current_user: support_bot, emails: ['cc@example.com'])
      end

      before do
        support_bot.update!(created_at: grandfathered_before + 1.day)
        stub_application_setting(phone_verification_enabled: true)
        stub_saas_features(identity_verification: true)
        project.add_reporter(support_bot)
      end

      it 'is not asked to verify', :aggregate_failures do
        expect(support_bot.identity_verified?).to be(true)
        expect(service.execute).to be_success
      end
    end
  end
end
