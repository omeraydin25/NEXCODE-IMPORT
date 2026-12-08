# frozen_string_literal: true

require 'spec_helper'

RSpec.describe NotificationService, :mailer, feature_category: :team_planning do
  include NotificationHelpers

  let_it_be_with_refind(:project) { create(:project, :public) }

  let_it_be(:ghost_user, freeze: true) { Users::Internal.in_organization(project.organization).ghost }

  let(:notification) { described_class.new }

  describe 'Keys' do
    describe '#new_key' do
      let(:key_options) { {} }
      let!(:key) { build_stubbed(:personal_key, key_options) }

      subject { notification.new_key(key) }

      it "sends email to key owner" do
        expect { subject }.to have_enqueued_email(key.id, mail: "new_ssh_key_email")
      end

      describe "never emails the ghost user" do
        let(:key_options) { { user: ghost_user } }

        it "does not send email to key owner" do
          expect { subject }.not_to have_enqueued_email(key.id, mail: "new_ssh_key_email")
        end
      end
    end
  end

  describe 'GpgKeys' do
    describe '#new_gpg_key' do
      let(:key_options) { {} }
      let(:key) { build_stubbed(:gpg_key, key_options) }

      subject { notification.new_gpg_key(key) }

      it "sends email to key owner" do
        expect { subject }.to have_enqueued_email(key.id, mail: "new_gpg_key_email")
      end

      describe "never emails the ghost user" do
        let(:key_options) { { user: ghost_user } }

        it "does not send email to key owner" do
          expect { subject }.not_to have_enqueued_email(key.id, mail: "new_gpg_key_email")
        end
      end
    end

    describe '#updated_gpg_key' do
      let(:key_options) { {} }
      let(:key) { build_stubbed(:gpg_key, key_options) }
      let(:subkey_fingerprints) { ['B549163445E929C75BE33C7EE481AAC4D2E3AE11'] }
      let(:user_ids) { ['Nannie Bernhard <nannie.bernhard@example.org>'] }

      subject { notification.updated_gpg_key(key, subkey_fingerprints, user_ids) }

      it "sends email to key owner" do
        expect { subject }
          .to have_enqueued_email(key.id, subkey_fingerprints, user_ids, mail: "updated_gpg_key_email")
      end

      describe "never emails the ghost user" do
        let(:key_options) { { user: ghost_user } }

        it "does not send email to key owner" do
          expect { subject }
            .not_to have_enqueued_email(key.id, subkey_fingerprints, user_ids, mail: "updated_gpg_key_email")
        end
      end
    end
  end

  describe 'AccessToken' do
    describe '#access_token_created' do
      let_it_be_with_reload(:user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: user) }

      subject(:notification_service) { notification.access_token_created(user, pat.name) }

      it 'sends email to the token owner' do
        expect { notification_service }.to have_enqueued_email(user, pat.name, mail: "access_token_created_email")
      end

      context 'when user is not allowed to receive notifications' do
        before do
          user.block!
        end

        it 'does not send email to the token owner' do
          expect { notification_service }.not_to have_enqueued_email(user, pat.name, mail: "access_token_created_email")
        end
      end
    end

    describe '#resource_access_token_about_to_expire' do
      let_it_be(:project_bot) { create(:user, :project_bot, username: 'project_bot') }
      let_it_be(:expiring_token) { "Expiring Token" }

      let_it_be(:owner1) { create(:user, username: 'owner1') }
      let_it_be(:owner2) { create(:user, username: 'owner2') }
      let_it_be(:maintainer) { create(:user, username: 'maintainer') }
      let_it_be_with_reload(:parent_group) { create(:group) }
      let_it_be_with_reload(:group) { create(:group, parent: parent_group) }

      subject(:notification_service) do
        notification.bot_resource_access_token_about_to_expire(project_bot, expiring_token)
      end

      context 'when the resource is a group' do
        before_all do
          group.add_owner(owner1)
          group.add_owner(owner2)
          group.add_reporter(project_bot)
          group.add_maintainer(maintainer)
        end

        it 'sends emails to the group owners' do
          expect { notification_service }.to(
            have_enqueued_email(
              owner1,
              project_bot.resource_bot_resource,
              expiring_token,
              {},
              mail: "bot_resource_access_token_about_to_expire_email"
            ).and(
              have_enqueued_email(
                owner2,
                project_bot.resource_bot_resource,
                expiring_token,
                {},
                mail: "bot_resource_access_token_about_to_expire_email"
              )
            )
          )
        end

        context 'when an owner cannot receive notifications' do
          before do
            allow(Ability).to receive(:allowed?).and_call_original
            allow(Ability).to receive(:allowed?).with(owner1, :receive_notifications).and_return(false)
          end

          it 'emails only the owners who can' do
            expect { notification_service }.to(
              have_enqueued_email(
                owner2,
                project_bot.resource_bot_resource,
                expiring_token,
                {},
                mail: "bot_resource_access_token_about_to_expire_email"
              ).and(
                not_enqueue_mail_with(Notify, :bot_resource_access_token_about_to_expire_email, owner1, any_args)
              )
            )
          end
        end

        it "logs notification sent message" do
          expect(Gitlab::AppLogger).to(
            receive(:info)
              .with({ message: "Notifying resource access token owner about expiring tokens",
                      class: described_class,
                      user_id: owner1.id })
          )

          expect(Gitlab::AppLogger).to(
            receive(:info)
            .with({ message: "Notifying resource access token owner about expiring tokens",
              class: described_class,
              user_id: owner2.id })
          )

          notification_service
        end

        it 'does not send an email to group maintainer' do
          expect { notification_service }.not_to(
            have_enqueued_email(
              maintainer,
              project_bot.resource_bot_resource,
              expiring_token,
              mail: "bot_resource_access_token_about_to_expire_email"
            )
          )
        end

        context 'when group has inherited members' do
          let_it_be(:parent_owner) { create(:user) }
          let_it_be(:expiring_token_1) { "Expiring Token 1" }
          let_it_be(:expiring_token_2) { "Expirigin Token 2" }

          subject(:notification_service) do
            notification.bot_resource_access_token_about_to_expire(project_bot, [expiring_token_1, expiring_token_2])
          end

          before_all do
            parent_group.add_owner(parent_owner)
          end

          before(:context) do
            group.resource_access_token_notify_inherited = true
            group.save!
          end

          # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
          after(:context) do
            group.resource_access_token_notify_inherited = nil
            group.save!
          end

          it 'sends email to inherited members' do
            expect { notification_service }.to(
              have_enqueued_email(
                owner1,
                project_bot.resource_bot_resource,
                [expiring_token_1, expiring_token_2],
                {},
                mail: "bot_resource_access_token_about_to_expire_email"
              ).and(
                have_enqueued_email(
                  parent_owner,
                  project_bot.resource_bot_resource,
                  [expiring_token_1, expiring_token_2],
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                )
              )
            )
          end

          context 'when multiple memberships exist for the same user' do
            before do
              parent_group.add_owner(owner1)

              # GroupFinder by default uses DISTINCT ON (user_id, invite_email), so the duplicate memberships
              # must have differences in these columns to produce duplicate emails
              member = Member.find_by(source: parent_group, user: owner1)
              member.update!(invite_email: owner1.email)
            end

            it 'does not send duplicate emails to owner1' do
              expect { notification_service }.to(
                have_enqueued_email(
                  owner1,
                  project_bot.resource_bot_resource,
                  [expiring_token_1, expiring_token_2],
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                ).once
              )
            end
          end

          shared_examples 'does not email inherited members' do
            it 'sends email to direct members' do
              expect { notification_service }.to(
                have_enqueued_email(
                  owner1,
                  project_bot.resource_bot_resource,
                  [expiring_token_1, expiring_token_2],
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                ).and(
                  have_enqueued_email(
                    owner2,
                    project_bot.resource_bot_resource,
                    [expiring_token_1, expiring_token_2],
                    {},
                    mail: "bot_resource_access_token_about_to_expire_email"
                  )
                )
              )
            end

            it 'does not send email to inherited members' do
              expect { notification_service }.not_to(
                have_enqueued_email(
                  parent_owner,
                  project_bot.resource_bot_resource,
                  [expiring_token_1, expiring_token_2],
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                )
              )
            end
          end

          context 'when instance setting resource_access_token_notify_inherited is enforced' do
            before do
              stub_application_setting(
                resource_access_token_notify_inherited: false,
                lock_resource_access_token_notify_inherited: true
              )
            end

            it_behaves_like 'does not email inherited members'
          end

          context 'when group setting resource_access_token_notify_inherited is false' do
            before(:context) do
              group.resource_access_token_notify_inherited = false
              group.save!
            end

            # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
            after(:context) do
              group.resource_access_token_notify_inherited = nil
              group.save!
            end

            it_behaves_like 'does not email inherited members'
          end

          context 'when parent group setting resource_access_token_notify_inherited is false' do
            before(:context) do
              parent_group.resource_access_token_notify_inherited = false
              parent_group.save!
            end

            # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
            after(:context) do
              parent_group.resource_access_token_notify_inherited = nil
              parent_group.save!
            end

            it_behaves_like 'does not email inherited members'
          end
        end
      end

      context 'when the resource is a project' do
        let_it_be(:namespace) { create(:namespace, :with_namespace_settings) }
        let_it_be_with_reload(:project) { create(:project, namespace: namespace) }

        before_all do
          project.add_maintainer(maintainer)
          project.add_reporter(project_bot)
        end

        it 'sends emails to the project maintainers and owners' do
          expect(project.owner).to be_a(User)

          expect { notification_service }.to(
            have_enqueued_email(
              maintainer,
              project_bot.resource_bot_resource,
              expiring_token,
              {},
              mail: "bot_resource_access_token_about_to_expire_email"
            ).and(
              have_enqueued_email(
                project.owner,
                project_bot.resource_bot_resource,
                expiring_token,
                {},
                mail: "bot_resource_access_token_about_to_expire_email"
              )
            )
          )
        end

        context 'when project has inherited members' do
          before_all do
            project.namespace = group
            project.save!
            group.add_owner(owner1)
            project.add_owner(owner2)
          end

          before(:context) do
            group.resource_access_token_notify_inherited = true
            group.save!
          end

          # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
          after(:context) do
            group.resource_access_token_notify_inherited = nil
            group.save!
          end

          it 'sends email to inherited members' do
            expect { notification_service }.to(
              have_enqueued_email(
                maintainer,
                project_bot.resource_bot_resource,
                expiring_token,
                {},
                mail: "bot_resource_access_token_about_to_expire_email"
              ).and(
                have_enqueued_email(
                  owner1,
                  project_bot.resource_bot_resource,
                  expiring_token,
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                )
              )
            )
          end

          context 'when multiple memberships exist for the same user' do
            before do
              parent_group.add_owner(owner1)

              # MembersFinder by default uses DISTINCT ON (user_id, invite_email), so the duplicate memberships
              # must have differences in these columns to produce duplicate emails
              member = Member.find_by(source: parent_group, user: owner1)
              member.update!(invite_email: owner1.email)
            end

            it 'does not send duplicate emails to owner1' do
              expect { notification_service }.to(
                have_enqueued_email(
                  owner1,
                  project_bot.resource_bot_resource,
                  expiring_token,
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                ).once
              )
            end
          end

          shared_examples 'does not email inherited members' do
            it 'sends email to direct members' do
              expect { notification_service }.to(
                have_enqueued_email(
                  maintainer,
                  project_bot.resource_bot_resource,
                  expiring_token,
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                ).and(
                  have_enqueued_email(
                    owner2,
                    project_bot.resource_bot_resource,
                    expiring_token,
                    {},
                    mail: "bot_resource_access_token_about_to_expire_email"
                  )
                )
              )
            end

            it 'does not send email to inherited members' do
              expect { notification_service }.not_to(
                have_enqueued_email(
                  owner1,
                  project_bot.resource_bot_resource,
                  expiring_token,
                  {},
                  mail: "bot_resource_access_token_about_to_expire_email"
                )
              )
            end
          end

          context 'when instance setting resource_access_token_notify_inherited is enforced' do
            before do
              stub_application_setting(
                resource_access_token_notify_inherited: false,
                lock_resource_access_token_notify_inherited: true
              )
            end

            it_behaves_like 'does not email inherited members'
          end

          context 'when group setting resource_access_token_notify_inherited is false' do
            before(:context) do
              group.resource_access_token_notify_inherited = false
              group.save!
            end

            # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
            after(:context) do
              group.resource_access_token_notify_inherited = nil
              group.save!
            end

            it_behaves_like 'does not email inherited members'
          end

          context 'when parent group setting resource_access_token_notify_inherited is false' do
            before(:context) do
              parent_group.lock_resource_access_token_notify_inherited = true
              parent_group.resource_access_token_notify_inherited = false
              parent_group.save!
            end

            # since this setting is on namespace_settings, it doesn't get automatically rolled back correctly
            after(:context) do
              parent_group.lock_resource_access_token_notify_inherited = false
              parent_group.resource_access_token_notify_inherited = nil
              parent_group.save!
            end

            it_behaves_like 'does not email inherited members'
          end
        end
      end

      # this should never happen in real-world usage, but we have to make rspec coverage happy
      context 'when resource is missing' do
        it 'raises an ArgumentError for invalid project bot' do
          allow(notification).to receive(:send_bot_rat_expiry_to_inherited?).and_return(true)
          resource_double = double('Not Real Class')
          allow(project_bot).to receive(:resource_bot_resource).and_return(resource_double)

          expect { notification_service }.to raise_error(ArgumentError)
        end
      end
    end

    describe '#access_token_about_to_expire' do
      let_it_be(:user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: user, expires_at: 5.days.from_now) }

      subject(:notification_service) { notification.access_token_about_to_expire(user, [pat.name]) }

      it 'sends email to the token owner' do
        expect { notification_service }.to have_enqueued_email(user, [pat.name], {}, mail: "access_token_about_to_expire_email")
      end

      context 'when the user cannot receive notifications' do
        before do
          allow(Ability).to receive(:allowed?).and_call_original
          allow(Ability).to receive(:allowed?).with(user, :receive_notifications).and_return(false)
        end

        it 'does not send the email' do
          expect { notification_service }.not_to have_enqueued_mail(Notify, :access_token_about_to_expire_email)
        end
      end

      it "logs notification sent message" do
        expect(Gitlab::AppLogger).to(
          receive(:info)
            .with({ message: "Notifying User about expiring tokens",
                    class: described_class,
                    user_id: user.id })
        )

        notification_service
      end
    end

    describe '#deploy_token_about_to_expire' do
      let_it_be(:project) { create(:project) }
      let_it_be(:regular_user) { create(:user) }
      let_it_be_with_reload(:project_owner) { create(:user) }
      let_it_be(:project_maintainer) { create(:user) }
      let_it_be(:deploy_token) { create(:deploy_token, expires_at: 5.days.from_now.iso8601) }
      let_it_be(:project_deploy_token) { create(:project_deploy_token, project: project, deploy_token: deploy_token) }

      before_all do
        project.add_owner(project_owner)
        project.add_maintainer(project_maintainer)
      end

      it 'sends emails to project owner and maintainer' do
        expect do
          notification.deploy_token_about_to_expire(project_owner, deploy_token.name, project)
        end.to have_enqueued_email(project_owner, deploy_token.name, project, {}, mail: "deploy_token_about_to_expire_email")

        expect do
          notification.deploy_token_about_to_expire(project_maintainer, deploy_token.name, project)
        end.to have_enqueued_email(project_maintainer, deploy_token.name, project, {}, mail: "deploy_token_about_to_expire_email")
      end

      it 'logs notification sent message for both users' do
        expect(Gitlab::AppLogger).to receive(:info).with({
          message: "Notifying user about expiring deploy tokens",
          class: described_class,
          user_id: project_owner.id
        })

        expect(Gitlab::AppLogger).to receive(:info).with({
          message: "Notifying user about expiring deploy tokens",
          class: described_class,
          user_id: project_maintainer.id
        })

        notification.deploy_token_about_to_expire(project_owner, deploy_token.name, project)
        notification.deploy_token_about_to_expire(project_maintainer, deploy_token.name, project)
      end

      context 'when user is not allowed to receive notifications' do
        before do
          project_owner.block!
        end

        it 'does not send email to blocked user' do
          expect do
            notification.deploy_token_about_to_expire(project_owner, deploy_token.name, project)
          end.not_to have_enqueued_email(project_owner, deploy_token.name, project, {}, mail: "deploy_token_about_to_expire_email")

          expect do
            notification.deploy_token_about_to_expire(project_maintainer, deploy_token.name, project)
          end.to have_enqueued_email(project_maintainer, deploy_token.name, project, {}, mail: "deploy_token_about_to_expire_email")
        end
      end

      context 'when user is neither owner nor maintainer' do
        let_it_be(:regular_user) { create(:user) }

        it 'does not send email to users without proper permissions' do
          expect do
            notification.deploy_token_about_to_expire(regular_user, deploy_token.name, project)
          end.not_to have_enqueued_email(regular_user, deploy_token.name, project, {}, mail: "deploy_token_about_to_expire_email")
        end

        it 'does not log notification message for unauthorized users' do
          expect(Gitlab::AppLogger).not_to receive(:info)
          notification.deploy_token_about_to_expire(regular_user, deploy_token.name, project)
        end
      end
    end

    describe '#access_token_expired' do
      let_it_be_with_reload(:user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: user) }

      subject { notification.access_token_expired(user, pat.name) }

      it 'sends email to the token owner' do
        expect { subject }.to have_enqueued_email(user, pat.name, mail: "access_token_expired_email")
      end

      context 'when user is not allowed to receive notifications' do
        before do
          user.block!
        end

        it 'does not send email to the token owner' do
          expect { subject }.not_to have_enqueued_email(user, pat.name, mail: "access_token_expired_email")
        end
      end
    end

    describe '#access_token_revoked' do
      let_it_be_with_reload(:user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: user) }

      subject(:notification_service) { notification.access_token_revoked(user, pat.name) }

      it 'sends email to the token owner without source' do
        expect { notification_service }.to have_enqueued_email(user, pat.name, nil, mail: "access_token_revoked_email")
      end

      it 'sends email to the token owner with source' do
        expect do
          notification.access_token_revoked(user, pat.name, 'secret_detection')
        end.to have_enqueued_email(user, pat.name, 'secret_detection', mail: "access_token_revoked_email")
      end

      context 'when user is not allowed to receive notifications' do
        before do
          user.block!
        end

        it 'does not send email to the token owner' do
          expect { notification_service }.not_to have_enqueued_email(user, pat.name, mail: "access_token_revoked_email")
        end
      end
    end

    describe '#access_token_rotated' do
      let_it_be_with_reload(:user) { create(:user) }
      let_it_be(:pat) { create(:personal_access_token, user: user) }

      subject(:notification_service) { notification.access_token_rotated(user, pat.name) }

      it 'sends email to the token owner' do
        expect { notification_service }.to have_enqueued_email(user, pat.name, mail: "access_token_rotated_email")
      end

      context 'when user is not allowed to receive notifications' do
        before do
          user.block!
        end

        it 'does not send email to the token owner' do
          expect { notification_service }.not_to have_enqueued_email(user, pat.name, mail: "access_token_rotated_email")
        end
      end
    end
  end

  describe 'SSH Keys' do
    let_it_be_with_reload(:user) { create(:user) }
    let_it_be(:fingerprints) { ["aa:bb:cc:dd:ee:zz"] }

    shared_context 'block user' do
      before do
        user.block!
      end
    end

    describe '#ssh_key_expired' do
      subject { notification.ssh_key_expired(user, fingerprints) }

      it 'sends email to the token owner' do
        expect { subject }.to have_enqueued_email(user, fingerprints, mail: "ssh_key_expired_email")
      end

      context 'when user is not allowed to receive notifications' do
        include_context 'block user'

        it 'does not send email to the token owner' do
          expect { subject }.not_to have_enqueued_email(user, fingerprints, mail: "ssh_key_expired_email")
        end
      end
    end

    describe '#ssh_key_expiring_soon' do
      subject { notification.ssh_key_expiring_soon(user, fingerprints) }

      it 'sends email to the token owner' do
        expect { subject }.to have_enqueued_email(user, fingerprints, mail: "ssh_key_expiring_soon_email")
      end

      context 'when user is not allowed to receive notifications' do
        include_context 'block user'

        it 'does not send email to the token owner' do
          expect { subject }.not_to have_enqueued_email(user, fingerprints, mail: "ssh_key_expiring_soon_email")
        end
      end
    end
  end
end
