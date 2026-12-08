# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Emails::ArtifactRegistryRoles, :aggregate_failures, feature_category: :artifact_registry do
  include EmailSpec::Matchers

  # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Records are loaded in the mailer
  let_it_be(:organization) { create(:organization) }
  let_it_be(:user) { create(:user, organization: organization) }
  let_it_be(:member) { create(:user, organization: organization) }
  # rubocop:enable RSpec/FactoryBot/AvoidCreate

  let(:grants) { [grant('namespace')] }

  # Only organization owners can open Organization Access, so most examples send to an owner.
  before_all do
    organization.organization_users.find_by(user: user).update!(access_level: Gitlab::Access::OWNER)
  end

  subject(:email) { Notify.artifact_registry_roles_granted_email(organization.id, user.id, grants) }

  def grant(resource_type, role = 'artifact_viewer')
    { 'resource_id' => SecureRandom.uuid, 'resource_type' => resource_type, 'role' => role }
  end

  describe '#artifact_registry_roles_granted_email' do
    let(:access_url) { Gitlab::Routing.url_helpers.artifact_registry_access_organization_url(organization) }
    let(:text_body) { email.text_part.decoded }
    let(:leave_text) do
      format(s_('ArtifactRegistry|If this was a mistake, you can %{link_start}leave Artifact Central%{link_end}.'),
        link_start: '', link_end: '')
    end

    let(:contact_admin_text) { s_('ArtifactRegistry|If this was a mistake, contact an Artifact Admin.') }

    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like 'a user cannot unsubscribe through footer link'
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    context 'when the role is granted on the namespace' do
      it 'sends the Artifact Central email' do
        expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
        expect(email).to be_delivered_to([user.notification_email_or_default])
        expect(text_body).to include(
          format(
            s_('ArtifactRegistry|You have been granted access to ' \
              '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} ' \
              'for %{organization_name} with the %{role_name} role. ' \
              'This role applies to all repositories across the organization.'),
            strong_start: '', strong_end: '', link_start: '', link_end: '', organization_name: organization.name,
            role_name: s_('ArtifactRegistry|Artifact Viewer')
          )
        )
        expect(Capybara.string(email.html_part.body.decoded)).to have_css('strong > a', text: 'Artifact Central')
        expect(text_body).to include(leave_text)
        expect(email).to have_body_text(access_url)
        expect(email).to have_body_text(access_url).in_text_part
        expect(email).not_to have_body_text(s_('ArtifactRegistry|View repositories'))
      end

      context 'with each role' do
        let(:role_names) do
          {
            artifact_viewer: s_('ArtifactRegistry|Artifact Viewer'),
            artifact_contributor: s_('ArtifactRegistry|Artifact Contributor'),
            artifact_manager: s_('ArtifactRegistry|Artifact Manager'),
            artifact_admin: s_('ArtifactRegistry|Artifact Admin')
          }
        end

        where(:role_key) { ArtifactRegistry::Roles::KEYS }

        with_them do
          let(:grants) { [grant('namespace', role_key.to_s)] }

          it 'names the role in both parts' do
            expect(email).to have_body_text(role_names.fetch(role_key))
            expect(email).to have_body_text(role_names.fetch(role_key)).in_text_part
          end
        end
      end

      it 'has no name for an unknown role' do
        expect(Notify.new.send(:artifact_registry_role_name, 'unknown')).to be_nil
      end

      it 'links the product to Artifact Central and the organization name to its home page' do
        html = Capybara.string(email.html_part.decoded)

        expect(html).to have_link('Artifact Central',
          href: Gitlab::Routing.url_helpers.artifact_registry_organization_index_url(organization))
        expect(html).to have_link(organization.name,
          href: Gitlab::Routing.url_helpers.organization_url(organization))
      end

      context 'when the organization_access_ui flag is enabled only for the recipient' do
        before do
          stub_feature_flags(organization_access_ui: user)
        end

        it 'links to leave Artifact Central' do
          expect(email).to have_body_text(access_url)
          expect(email).to have_body_text(access_url).in_text_part
        end
      end

      context 'when the organization_access_ui flag is disabled' do
        before do
          stub_feature_flags(organization_access_ui: false)
        end

        it 'asks the user to contact an admin instead of linking to leave' do
          expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
          expect(email).to have_body_text(contact_admin_text)
          expect(email).to have_body_text(contact_admin_text).in_text_part
          expect(text_body).not_to include(leave_text)
          expect(email).not_to have_body_text(access_url)
        end
      end

      context 'when the recipient is a regular organization member' do
        subject(:email) { Notify.artifact_registry_roles_granted_email(organization.id, member.id, grants) }

        before do
          allow(::ArtifactRegistry::AccessManagerCheckService).to receive(:cached_execute)
            .with(current_user: member, organization: organization).and_return(false)
        end

        it 'asks the user to contact an admin instead of linking to a page they cannot open' do
          expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
          expect(email).to have_body_text(contact_admin_text)
          expect(email).to have_body_text(contact_admin_text).in_text_part
          expect(text_body).not_to include(leave_text)
          expect(email).not_to have_body_text(access_url)
        end
      end

      context 'when the recipient is a namespace Artifact Admin' do
        subject(:email) { Notify.artifact_registry_roles_granted_email(organization.id, member.id, grants) }

        before do
          allow(::ArtifactRegistry::AccessManagerCheckService).to receive(:cached_execute)
            .with(current_user: member, organization: organization).and_return(true)
        end

        it 'links to leave Artifact Central, like the Organization Access page allows' do
          expect(text_body).to include(leave_text)
          expect(email).to have_body_text(access_url)
          expect(email).to have_body_text(access_url).in_text_part
          expect(email).not_to have_body_text(contact_admin_text)
        end

        context 'when the organization_access_ui flag is disabled' do
          before do
            stub_feature_flags(organization_access_ui: false)
          end

          it 'asks the user to contact an admin instead of linking to leave' do
            expect(email).to have_body_text(contact_admin_text)
            expect(email).not_to have_body_text(access_url)
          end
        end
      end
    end

    context 'when the role is granted on one repository' do
      let(:grants) { [grant('repository', 'artifact_contributor')] }

      it 'sends the repository email with the role' do
        expect(email).to have_subject(s_('ArtifactRegistry|Access to a repository in Artifact Central was granted'))
        expect(text_body).to include(
          format(
            s_('ArtifactRegistry|You have been granted access to a repository in ' \
              '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} ' \
              'for %{organization_name} with the %{role_name} role.'),
            strong_start: '', strong_end: '', link_start: '', link_end: '', organization_name: organization.name,
            role_name: s_('ArtifactRegistry|Artifact Contributor')
          )
        )
        expect(email).to have_body_text(contact_admin_text)
        expect(email).not_to have_body_text(access_url)
      end

      it 'does not look up the registry slug' do
        expect_next_found_instance_of(Organizations::Organization) do |found|
          expect(found).not_to receive(:artifact_registry_resolved_slug)
        end

        email.deliver_now
      end
    end

    context 'when roles are granted on many repositories' do
      let(:grants) { [grant('repository', 'artifact_manager'), grant('repository'), grant('repository')] }

      it 'sends the repositories email with a count and a link' do
        expect(email).to have_subject(
          format(
            ns_('ArtifactRegistry|Access to %{count} repository in Artifact Central was granted',
              'ArtifactRegistry|Access to %{count} repositories in Artifact Central was granted', 3),
            count: 3
          )
        )
        expect(text_body).to include(
          format(
            ns_('ArtifactRegistry|You have been granted access to %{count} repository in ' \
              '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} for %{organization_name}.',
              'ArtifactRegistry|You have been granted access to %{count} repositories in ' \
                '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} ' \
                'for %{organization_name}.', 3),
            count: 3, strong_start: '', strong_end: '', link_start: '', link_end: '',
            organization_name: organization.name
          )
        )
        expect(email).to have_body_text(s_('ArtifactRegistry|View repositories'))
        expect(email).to have_body_text(contact_admin_text)
        expect(email).to have_body_text(contact_admin_text).in_text_part
      end

      context 'when the registry slug resolves' do
        let(:repositories_url) do
          Gitlab::Routing.url_helpers.artifact_registry_repositories_organization_url(organization, 'acme')
        end

        before do
          allow_next_found_instance_of(Organizations::Organization) do |found|
            allow(found).to receive(:artifact_registry_resolved_slug).and_return('acme')
          end
        end

        it 'links to the registry repositories page' do
          expect(email).to have_body_text(repositories_url)
          expect(text_body).to include("#{s_('ArtifactRegistry|View repositories')}: #{repositories_url}")
        end
      end

      context 'when the registry slug does not resolve' do
        let(:index_url) { Gitlab::Routing.url_helpers.artifact_registry_organization_index_url(organization) }

        it 'links View repositories to the Artifact Central index page' do
          html = Capybara.string(email.html_part.decoded)

          expect(html).to have_link(s_('ArtifactRegistry|View repositories'), href: index_url)
          expect(text_body).to include("#{s_('ArtifactRegistry|View repositories')}: #{index_url}")
        end
      end
    end

    context 'when the namespace and a repository are granted together' do
      let(:grants) { [grant('repository', 'artifact_manager'), grant('namespace')] }

      it 'sends the Artifact Central email and also names the repository role' do
        expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
        expect(email).to have_body_text(s_('ArtifactRegistry|Artifact Viewer'))
        expect(email).to have_body_text(s_('ArtifactRegistry|Artifact Manager'))
        expect(email).to have_body_text(access_url)
        expect(email).to have_body_text(access_url).in_text_part
        expect(email).not_to have_body_text(contact_admin_text)
      end
    end

    context 'when the namespace and many repositories are granted together' do
      let(:grants) { [grant('namespace'), grant('repository'), grant('repository')] }

      it 'sends the Artifact Central email with the repository count and link' do
        expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
        expect(text_body).to include(
          format(
            ns_('ArtifactRegistry|You have been granted access to %{count} repository in ' \
              '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} for %{organization_name}.',
              'ArtifactRegistry|You have been granted access to %{count} repositories in ' \
                '%{strong_start}%{link_start}Artifact Central%{link_end}%{strong_end} ' \
                'for %{organization_name}.', 2),
            count: 2, strong_start: '', strong_end: '', link_start: '', link_end: '',
            organization_name: organization.name
          )
        )
        expect(email).to have_body_text(s_('ArtifactRegistry|View repositories'))
        expect(email).to have_body_text(s_('ArtifactRegistry|View repositories')).in_text_part
      end
    end

    context 'when the recipient prefers another language' do
      let_it_be(:french_member) { create(:user, organization: organization, preferred_language: 'fr') } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Loaded in the mailer

      subject(:email) { Notify.artifact_registry_roles_granted_email(organization.id, french_member.id, grants) }

      it 'builds the subject in the recipient locale' do
        expect(Gitlab::I18n).to receive(:with_user_locale).with(french_member).and_call_original

        expect(email).to have_subject(s_('ArtifactRegistry|Access to Artifact Central was granted'))
      end
    end

    shared_examples 'does not deliver the email' do
      it { expect(email.message).to be_a(ActionMailer::Base::NullMail) }
    end

    context 'when the user disabled notifications' do
      before do
        user.global_notification_setting.update!(level: :disabled)
      end

      it_behaves_like 'does not deliver the email'
    end

    context 'when the user is blocked' do
      let_it_be(:user) { create(:user, :blocked, organization: organization) } # rubocop:disable RSpec/FactoryBot/AvoidCreate -- Loaded in the mailer

      it_behaves_like 'does not deliver the email'
    end

    context 'when the user email bounces' do
      before do
        stub_application_setting(mailgun_events_enabled: true)
        allow(Gitlab::ApplicationRateLimiter).to receive(:peek).and_call_original
        allow(Gitlab::ApplicationRateLimiter).to receive(:peek)
          .with(:permanent_email_failure, scope: { email: user.notification_email_or_default }).and_return(true)
      end

      it_behaves_like 'does not deliver the email'
    end

    context 'when the organization does not exist' do
      subject(:email) { Notify.artifact_registry_roles_granted_email(non_existing_record_id, user.id, grants) }

      it_behaves_like 'does not deliver the email'
    end

    context 'when the user does not exist' do
      subject(:email) { Notify.artifact_registry_roles_granted_email(organization.id, non_existing_record_id, grants) }

      it_behaves_like 'does not deliver the email'
    end
  end
end
