# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::ServiceAccounts::GroupCreateService, feature_category: :user_management do
  let_it_be(:organization) { create(:organization) }
  let_it_be(:group) { create(:group) }
  let_it_be(:subgroup) { create(:group, :private, parent: group) }

  let(:namespace_id) { group.id }

  subject(:service) do
    described_class.new(current_user, { organization_id: organization.id, namespace_id: namespace_id })
  end

  context 'when self-managed' do
    before do
      allow(License).to receive(:current).and_return(license)
    end

    context 'when current user is an admin', :enable_admin_mode do
      let_it_be(:current_user) { create(:admin) }

      context 'when subscription is of starter plan' do
        let(:license) { create(:license, plan: License::STARTER_PLAN) }

        it 'creates a service account successfully (treated as free tier, under seat limit)' do
          expect(result.status).to eq(:success)
        end
      end

      context 'when subscription is ultimate tier' do
        let(:license) { create(:license, plan: License::ULTIMATE_PLAN) }

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group.id}" }
        end

        describe 'uniquifying the username' do
          let_it_be(:username_param) { 'a-users-username' }

          let(:params) { { organization_id: organization.id, namespace_id: namespace_id, username: username_param } }

          subject(:service) { described_class.new(current_user, params, uniquify_provided_username:) }

          context 'when uniquify_provided_username is true' do
            let(:uniquify_provided_username) { true }

            context 'when a user with the username already exists' do
              let_it_be(:existing_user) { create(:user, username: username_param) }

              it 'uniquifies the username by appending a short random string to the end' do
                username = result.payload[:user].username

                expect(username).to start_with(username_param)
                expect(username.length).to eq(username_param.length + 7)
              end

              it 'does not change the email' do
                email = result.payload[:user].email
                expect(email).to start_with("service_account_group_#{namespace_id}")
              end
            end

            context 'when a namespace with the username already exists' do
              let_it_be(:existing_namespace) { create(:group, path: username_param) }

              it 'uniquifies the username by appending a short random string to the end' do
                username = result.payload[:user].username

                expect(username).to start_with(username_param)
                expect(username.length).to eq(username_param.length + 7)
              end
            end

            context 'when neither a user nor namespace with the username exists' do
              it 'does not uniquify the username' do
                username = result.payload[:user].username

                expect(username).to eq(username_param)
              end
            end
          end

          context 'when uniquify_provided_username is false' do
            let(:uniquify_provided_username) { false }

            context 'when the username already exists' do
              let!(:existing_user) { create(:user, :with_namespace, username: username_param) }

              it 'fails to create the user' do
                expect(result.status).to eq(:error)
                expect(result.message).to eq('Username has already been taken')
              end
            end

            context 'when the username does not exist' do
              it 'creates the username without uniquifying it' do
                expect(result.status).to eq(:success)
                expect(result.payload[:user].username).to eq(username_param)
              end
            end

            context 'when not providing a username parameter' do
              before do
                params.delete(:username)
              end

              it 'appends a long random string to the end' do
                username = result.payload[:user].username
                username_prefix = "service_account_group_#{namespace_id}_"

                expect(username).to start_with(username_prefix)
                expect(username.length).to eq(username_prefix.length + 32)
              end
            end
          end
        end

        context 'when namespace_id does not exist' do
          let(:namespace_id) { non_existing_record_id }

          it 'returns an error' do
            expect(result.status).to eq(:error)
            expect(result.message).to eq(
              s_('ServiceAccount|User does not have permission to create a service account in this group.')
            )
          end
        end
      end

      context 'when subscription is of premium tier' do
        let(:license) { create(:license, plan: License::PREMIUM_PLAN) }

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group.id}" }
        end

        it 'sets provisioned by group' do
          expect(result.payload[:user].provisioned_by_group_id).to eq(group.id)
        end

        context 'when the group is invalid' do
          let(:namespace_id) { non_existing_record_id }

          it 'produces an error', :aggregate_failures do
            expect(result.status).to eq(:error)
            expect(result.message).to eq(
              s_('ServiceAccount|User does not have permission to create a service account in this group.')
            )
          end
        end
      end
    end

    context 'when current user is not an admin' do
      let(:license) { create(:license, plan: License::ULTIMATE_PLAN) }

      context 'when group owner' do
        let_it_be(:current_user) { create(:user, owner_of: group) }

        context 'when application setting is disabled' do
          before do
            stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: false)
          end

          it 'produces an error', :aggregate_failures do
            expect(result.status).to eq(:error)
            expect(result.message).to eq(
              s_('ServiceAccount|User does not have permission to create a service account in this group.')
            )
          end

          context 'when gitlab_com_subscriptions saas feature is available', :saas_gitlab_com_subscriptions do
            it 'produces an error', :aggregate_failures do
              expect(result.status).to eq(:error)
              expect(result.message).to include('does not have permission')
            end
          end
        end

        context 'when application setting is enabled' do
          before do
            stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
          end

          it_behaves_like 'service account creation success' do
            let(:username_prefix) { "service_account_group_#{group.id}" }
          end

          context 'when gitlab_com_subscriptions saas feature is available', :saas, :saas_gitlab_com_subscriptions do
            let_it_be(:group) { create(:group_with_plan, plan: :premium_plan, owners: current_user) }

            it_behaves_like 'service account creation success' do
              let(:username_prefix) { "service_account_group_#{group.id}" }
            end
          end

          context 'when the group is subgroup' do
            let(:namespace_id) { subgroup.id }

            it_behaves_like 'service account creation success' do
              let(:username_prefix) { "service_account_group_#{namespace_id}" }
            end
          end
        end
      end
    end
  end

  describe '#creation_allowed?', :saas, :enable_admin_mode, :saas_gitlab_com_subscriptions do
    let_it_be(:current_user) { create(:admin) }
    let_it_be(:group_for_delegation) { create(:group) }
    let(:namespace_id) { group_for_delegation.id }

    before do
      create(:gitlab_subscription, :ultimate, namespace: group_for_delegation)
    end

    it 'delegates to Authn::ServiceAccounts.creation_allowed_for_saas?' do
      expect(::Authn::ServiceAccounts).to receive(:creation_allowed_for_saas?)
        .with(group_for_delegation)
        .and_call_original

      service.execute
    end
  end

  context 'when SaaS', :saas, :saas_gitlab_com_subscriptions do
    context 'when current user is an admin', :enable_admin_mode do
      let_it_be(:current_user) { create(:admin) }

      context 'when subscription is of gold tier' do
        let_it_be(:group_with_gold) { create(:group) }
        let(:namespace_id) { group_with_gold.id }

        before do
          create(:gitlab_subscription, :gold, namespace: group_with_gold, seats: 0)
        end

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group_with_gold.id}" }
        end

        it 'sets provisioned by group' do
          expect(result.payload[:user].provisioned_by_group_id).to eq(group_with_gold.id)
        end

        context 'when the group is invalid' do
          let(:namespace_id) { non_existing_record_id }

          it 'produces an error', :aggregate_failures do
            expect(result.status).to eq(:error)
            expect(result.message).to eq(
              s_('ServiceAccount|User does not have permission to create a service account in this group.')
            )
          end
        end
      end

      context 'when subscription is of ultimate tier' do
        let_it_be(:group_with_ultimate) { create(:group) }
        let(:namespace_id) { group_with_ultimate.id }

        before do
          create(:gitlab_subscription, :ultimate, namespace: group_with_ultimate, seats: 10)
        end

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group_with_ultimate.id}" }
        end

        it 'sets provisioned by group' do
          expect(result.payload[:user].provisioned_by_group_id).to eq(group_with_ultimate.id)
        end
      end

      context 'when subscription is of premium tier' do
        let_it_be(:group_with_premium) { create(:group) }
        let(:namespace_id) { group_with_premium.id }

        before do
          create(:gitlab_subscription, :premium, namespace: group_with_premium)
        end

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group_with_premium.id}" }
        end
      end

      context 'when namespace_id does not exist' do
        let(:namespace_id) { non_existing_record_id }

        it 'returns an error due to invalid namespace' do
          expect(result.status).to eq(:error)
          expect(result.message).to eq(
            s_('ServiceAccount|User does not have permission to create a service account in this group.')
          )
        end
      end

      context 'when namespace_id param is not provided' do
        subject(:service) do
          described_class.new(current_user, { organization_id: organization.id })
        end

        it 'returns an error due to missing namespace' do
          expect(result.status).to eq(:error)
          expect(result.message).to eq(
            s_('ServiceAccount|User does not have permission to create a service account in this group.')
          )
        end
      end
    end

    context 'when current user is a group owner' do
      let_it_be(:group_with_trial) { create(:group) }
      let_it_be(:current_user) { create(:user, owner_of: group_with_trial) }
      let(:namespace_id) { group_with_trial.id }

      before do
        stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
      end

      context 'when subscription of type trial' do
        before do
          create(:gitlab_subscription, :active_trial, namespace: group_with_trial, hosted_plan: create(:ultimate_plan))
        end

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group_with_trial.id}" }
        end

        it 'sets provisioned by group' do
          expect(result.payload[:user].provisioned_by_group_id).to eq(group_with_trial.id)
        end
      end

      context 'when namespace has an active paid subscription' do
        let_it_be(:group_with_paid) { create(:group, owners: current_user) }
        let(:namespace_id) { group_with_paid.id }

        before do
          create(:gitlab_subscription, :premium, namespace: group_with_paid)
        end

        it_behaves_like 'service account creation success' do
          let(:username_prefix) { "service_account_group_#{group_with_paid.id}" }
        end
      end
    end

    describe 'email confirmation' do
      let_it_be(:current_user) { create(:user, owner_of: group) }
      let_it_be(:subgroup) { create(:group, parent: group) }

      let(:email) { 'service_account@test.com' }
      let(:namespace_id) { subgroup.id }

      subject(:service) do
        described_class.new(current_user,
          { organization_id: organization.id, namespace_id: namespace_id, email: email })
      end

      before do
        stub_application_setting_enum('email_confirmation_setting', 'hard')
        stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
        stub_licensed_features(domain_verification: true)
      end

      context 'when the root ancestor owns the email domain' do
        before do
          create(:pages_domain, project: create(:project, group: group), domain: 'test.com')
        end

        it 'creates the service account without requiring confirmation', :aggregate_failures do
          response = service.execute

          expect(response.status).to eq(:success)
          expect(response.payload[:user].email).to eq(email)
          expect(response.payload[:user].confirmed?).to be(true)
        end

        context 'when the service account belongs to the top-level group' do
          let(:namespace_id) { group.id }

          it 'creates the service account without requiring confirmation', :aggregate_failures do
            response = service.execute

            expect(response.status).to eq(:success)
            expect(response.payload[:user].email).to eq(email)
            expect(response.payload[:user].confirmed?).to be(true)
          end
        end

        context 'when the current user is a subgroup owner with no root group membership' do
          let_it_be(:current_user) { create(:user, owner_of: subgroup) }

          it 'creates the service account without requiring confirmation', :aggregate_failures do
            response = service.execute

            expect(response.status).to eq(:success)
            expect(response.payload[:user].email).to eq(email)
            expect(response.payload[:user].confirmed?).to be(true)
          end
        end
      end

      context 'when the root ancestor owns the email domain but has not verified it' do
        before do
          create(:pages_domain, :unverified, project: create(:project, group: group), domain: 'test.com')
        end

        it 'requires confirmation of the email', :aggregate_failures do
          response = service.execute

          expect(response.status).to eq(:success)
          expect(response.payload[:user].email).to eq(email)
          expect(response.payload[:user].confirmed?).to be(false)
        end
      end

      context 'when another top-level group owns the email domain' do
        before do
          create(:pages_domain, project: create(:project, group: create(:group)), domain: 'test.com')
        end

        it 'requires confirmation of the email', :aggregate_failures do
          response = service.execute

          expect(response.status).to eq(:success)
          expect(response.payload[:user].email).to eq(email)
          expect(response.payload[:user].confirmed?).to be(false)
        end
      end

      context 'when no group owns the email domain' do
        it 'requires confirmation of the email', :aggregate_failures do
          response = service.execute

          expect(response.status).to eq(:success)
          expect(response.payload[:user].email).to eq(email)
          expect(response.payload[:user].confirmed?).to be(false)
        end
      end
    end

    context 'when current user is not a group owner' do
      let_it_be(:group_with_ultimate) { create(:group) }
      let_it_be(:current_user) { create(:user, maintainer_of: group_with_ultimate) }
      let_it_be(:group) { group_with_ultimate }

      before do
        create(:gitlab_subscription, :ultimate, namespace: group_with_ultimate, seats: 10)
        stub_ee_application_setting(allow_top_level_group_owners_to_create_service_accounts: true)
      end

      it 'produces an error', :aggregate_failures do
        expect(result.status).to eq(:error)
        expect(result.message).to include('does not have permission')
      end
    end
  end

  describe 'audit events' do
    before do
      allow(License).to receive(:current).and_return(create(:license, plan: License::ULTIMATE_PLAN))
      # Service account creation triggers multiple audit events through the EE prepend chain
      allow(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(name: 'user_created')).and_call_original
      allow(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(name: 'email_created'))
      allow(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(name: 'email_confirmation_sent'))
    end

    context 'for group-level service account', :enable_admin_mode do
      let_it_be(:current_user) { create(:admin) }

      it 'logs a service_account_created audit event' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
          name: 'service_account_created'
        )).and_call_original

        service.execute
      end

      it 'sets scope to the group' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
          name: 'service_account_created'
        )) do |args|
          expect(args[:scope]).to eq(group)
          expect(args[:target_details]).to eq(args[:target].username)
        end

        service.execute
      end
    end

    context 'when using skip_owner_check path', :enable_admin_mode do
      let_it_be(:current_user) { create(:user, maintainer_of: group) }

      let(:params) do
        { organization_id: organization.id, namespace_id: namespace_id, skip_owner_check: true,
          composite_identity_enforced: true }
      end

      subject(:service) { described_class.new(current_user, params) }

      it 'still logs a service_account_created audit event' do
        expect(::Gitlab::Audit::Auditor).to receive(:audit).with(hash_including(
          name: 'service_account_created',
          scope: group
        )).and_call_original

        result = service.execute

        expect(result.status).to eq(:success)
      end
    end

    context 'when creation fails' do
      let_it_be(:current_user) { create(:user) }

      it 'does not log a service_account_created audit event' do
        expect(::Gitlab::Audit::Auditor).not_to receive(:audit).with(hash_including(
          name: 'service_account_created'
        ))

        service.execute
      end
    end
  end

  def result
    service.execute
  end
end
