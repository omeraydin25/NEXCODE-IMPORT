# frozen_string_literal: true

require 'spec_helper'
require 'email_spec'

RSpec.describe Notify, feature_category: :shared do
  include EmailSpec::Helpers
  include EmailSpec::Matchers
  include EmailHelpers
  include RepoHelpers

  include_context 'gitlab email notification'

  RSpec.shared_examples 'epic notifications with reply' do
    it_behaves_like 'having group identification headers'

    it_behaves_like 'it should show Gmail Actions View Epic link'

    it_behaves_like 'an unsubscribeable thread'

    it 'has the characteristics of a threaded reply' do
      host = Gitlab.config.gitlab.host
      route_key = "#{epic.class.model_name.singular_route_key}_#{epic.id}"

      aggregate_failures do
        is_expected.to have_header('Message-ID', /\A<.*@#{host}>\Z/)
        is_expected.to have_header('In-Reply-To', "<#{route_key}@#{host}>")
        is_expected.to have_header('References',  /\A<reply-.*@#{host}> <#{route_key}@#{host}>\Z/)
        is_expected.to have_subject(/^Re: /)
      end
    end

    it 'has a Reply-To header' do
      is_expected.to have_header 'Reply-To', /<reply+(.*)@#{Gitlab.config.gitlab.host}>\Z/
    end

    it 'has the correct subject and body' do
      email_subject = "Re: #{epic.group.name} | #{epic.title} (#{epic.to_reference})"

      aggregate_failures do
        is_expected.to have_subject(email_subject)
        is_expected.to have_body_text(email_body)
      end
    end
  end

  let_it_be_with_reload(:user) { create(:user) }
  let_it_be(:current_user, freeze: false) { create(:user, email: "current@email.com") }
  let_it_be(:assignee, freeze: false) { create(:user, email: 'assignee@example.com', name: 'John Doe') }
  let_it_be(:assignee2, freeze: false) { create(:user, email: 'assignee2@example.com', name: 'Jane Doe') }

  let_it_be_with_reload(:merge_request) do
    create(
      :merge_request,
      source_project: project,
      target_project: project,
      author: current_user,
      assignees: [assignee, assignee2],
      description: 'Awesome description'
    )
  end

  let_it_be_with_reload(:issue) do
    create(
      :issue,
      author: current_user,
      assignees: [assignee],
      project: project,
      description: 'My awesome description!'
    )
  end

  let_it_be_with_reload(:project2) { create(:project, :repository) }
  let_it_be_with_reload(:merge_request_without_assignee) do
    create(
      :merge_request,
      source_project: project2,
      author: current_user,
      description: 'Awesome description'
    )
  end

  context 'for a project' do
    context 'for merge requests' do
      describe 'that are approved' do
        let_it_be_with_reload(:last_approver) { create(:user) }

        subject { described_class.approved_merge_request_email(recipient.id, merge_request.id, last_approver.id) }

        before_all do
          merge_request.approvals.create!(user: assignee)
          merge_request.approvals.create!(user: last_approver)
        end

        it_behaves_like 'a multiple recipients email'
        it_behaves_like 'an answer to an existing thread with reply-by-email enabled' do
          let(:model) { merge_request }
        end

        it_behaves_like 'it should show Gmail Actions View Merge request link'
        it_behaves_like 'an unsubscribeable thread'

        it 'is sent as the last approver' do
          expect_sender(last_approver)
        end

        it 'has the correct subject' do
          is_expected.to have_attributes(
            subject: a_string_including("#{merge_request.title} (#{merge_request.to_reference})")
          )
        end

        it 'contains the new status' do
          is_expected.to have_body_text('approved')
        end

        it 'contains a link to the merge request' do
          is_expected.to have_body_text(project_merge_request_path(project, merge_request))
        end

        it 'contains the names of all of the approvers' do
          names = merge_request.approvals.map { |a| a.user.name }

          aggregate_failures do
            names.each { |name| is_expected.to have_body_text(name) }
          end
        end

        it 'contains the names of all assignees' do
          names = merge_request.assignees.map(&:name)

          aggregate_failures do
            names.each { |name| is_expected.to have_body_text(name) }
          end
        end

        context 'when merge request has no assignee' do
          before do
            merge_request.update!(assignees: [])
          end

          it 'does not show the assignee' do
            is_expected.not_to have_body_text 'Assignee'
          end
        end

        context 'when an approval does not match an approval rule' do
          before_all do
            create(:approval_merge_request_rule, merge_request: merge_request, approvals_required: 1, users: [assignee])
          end

          before do
            stub_licensed_features(merge_request_approvers: true)
          end

          it 'counts only the approvals that match a rule' do
            is_expected.to have_body_text('Merge request was approved (1/1)')
          end
        end
      end

      describe 'that are unapproved' do
        let_it_be_with_reload(:last_unapprover) { create(:user) }

        subject { described_class.unapproved_merge_request_email(recipient.id, merge_request.id, last_unapprover.id) }

        before_all do
          merge_request.approvals.create!(user: assignee)
        end

        it_behaves_like 'a multiple recipients email'
        it_behaves_like 'an answer to an existing thread with reply-by-email enabled' do
          let(:model) { merge_request }
        end

        it_behaves_like 'it should show Gmail Actions View Merge request link'
        it_behaves_like 'an unsubscribeable thread'

        it 'is sent as the last unapprover' do
          expect_sender(last_unapprover)
        end

        it 'has the correct subject' do
          is_expected.to have_attributes(
            subject: a_string_including("#{merge_request.title} (#{merge_request.to_reference})")
          )
        end

        it 'contains the new status' do
          is_expected.to have_body_text('unapproved')
        end

        it 'contains a link to the merge request' do
          is_expected.to have_body_text(project_merge_request_path(project, merge_request))
        end

        it 'contains the names of all of the approvers' do
          names = merge_request.approvals.map { |a| a.user.name }

          aggregate_failures do
            names.each { |name| is_expected.to have_body_text(name) }
          end
        end

        it 'contains the names of all assignees' do
          names = merge_request.assignees.map(&:name)

          aggregate_failures do
            names.each { |name| is_expected.to have_body_text(name) }
          end
        end

        context 'when an approval does not match an approval rule' do
          before_all do
            create(:approval_merge_request_rule, merge_request: merge_request, approvals_required: 1, users: [assignee2])
          end

          before do
            stub_licensed_features(merge_request_approvers: true)
          end

          it 'counts only the approvals that match a rule' do
            is_expected.to have_body_text('Merge request was unapproved (0/1)')
          end
        end
      end
    end

    context 'for merge requests without assignee' do
      describe 'that are unapproved' do
        let(:last_unapprover) { create(:user) }

        subject { described_class.unapproved_merge_request_email(recipient.id, merge_request_without_assignee.id, last_unapprover.id) }

        it 'contains the new status' do
          is_expected.to have_body_text('unapproved')
        end
      end
    end

    context 'for notes carrying a Duo Workplan question' do
      let(:payload) do
        {
          type: 'closed',
          question: 'Where should the limit live?',
          multiple: false,
          options: [
            { id: 'shell', label: 'In gitlab-shell', recommended: true },
            { id: 'api', label: 'In the internal API' }
          ]
        }.to_json
      end

      let(:body) { "Please pick one.\n\n```json:duo-question\n#{payload}\n```" }
      let(:intro) { 'Choose one of these options, or answer in your own words:' }

      it 'presents options from flow service accounts in both MIME parts', :request_store do
        consumer = create(:ai_catalog_item_consumer, :for_flow, group: group, project: nil)
        note = create(:note, project: project, noteable: issue, note: body, author: consumer.service_account)

        expect(::Ai::Catalog::ItemConsumer).to receive(:for_service_account).once.and_call_original

        mail = described_class.note_issue_email(recipient.id, note.id)

        expect(mail.html_part.body.to_s).to include(intro)
            .and include('In gitlab-shell')
            .and exclude('json:duo-question')

        # The full bullet, as the reader sees it. `(Recommended)` alone never passes
        # through the escaping, so it would stay green even if escaping mangled the
        # label around it.
        expect(mail.text_part.body.to_s)
          .to include('- **In gitlab-shell** (Recommended)')
          .and include('- **In the internal API**')
          .and exclude('json:duo-question')
          .and exclude('gitlab\\-shell')
      end

      it 'rewrites without relying on the workflow link' do
        consumer = create(:ai_catalog_item_consumer, :for_flow, group: group, project: nil)
        note = Notes::CreateService.new(project, consumer.service_account,
          { noteable: issue, note: body, internal: false }).execute

        expect(note).to be_persisted
        expect(note.duo_created_workflow_link).to be_nil

        mail = described_class.note_issue_email(recipient.id, note.id)

        expect(mail.text_part.body.to_s).to include(intro).and exclude('json:duo-question')
      end

      it 'still rewrites after the flow is disabled' do
        consumer = create(:ai_catalog_item_consumer, :for_flow, group: group, project: nil, enabled: false)
        note = create(:note, project: project, noteable: issue, note: body, author: consumer.service_account)

        mail = described_class.note_issue_email(recipient.id, note.id)

        expect(mail.text_part.body.to_s).to include(intro).and exclude('json:duo-question')
      end

      it 'leaves payloads from other authors unchanged' do
        authors = [create(:user), create(:user, :service_account), create(:user, :project_bot)]

        aggregate_failures do
          authors.each do |author|
            note = create(:note, project: project, noteable: issue, note: body, author: author)
            mail = described_class.note_issue_email(recipient.id, note.id)

            expect(mail.text_part.body.to_s).to include('json:duo-question').and exclude(intro)
          end
        end
      end
    end

    context 'for a note referencing a scoped label' do
      let_it_be(:scoped_label) { create(:label, name: 'pipeline::tier-3', project: project) }

      let(:note) { create(:note_on_issue, noteable: issue, project: project, note: scoped_label.to_reference) }

      subject { described_class.note_issue_email(recipient.id, note.id) }

      before_all do
        project.add_developer(recipient)
      end

      before do
        stub_licensed_features(scoped_labels: true)
      end

      it 'draws the scope border with a literal colour', :aggregate_failures do
        label = Nokogiri::HTML5.fragment(subject.html_part.body.to_s).at_css('.gl-label-scoped')

        expect(label['style']).to include("border-color: #{scoped_label.color}")
        expect(label.css('.gl-label-text, .gl-label-text-scoped').map(&:text)).to eq(%w[pipeline tier-3])
      end
    end
  end

  context 'for a group' do
    describe 'for epics' do
      let_it_be_with_reload(:epic) { create(:epic, group: group) }

      before do
        stub_licensed_features(epics: true)
      end

      context 'when the epic is new' do
        subject { described_class.new_epic_email(recipient.id, epic.id) }

        it_behaves_like 'an epic email starting a new thread with reply-by-email enabled' do
          let(:model) { epic }
        end

        it_behaves_like 'it should show Gmail Actions View Epic link'
        it_behaves_like 'an unsubscribeable thread'
        it_behaves_like 'having group identification headers'

        it 'has the correct subject and body' do
          prefix = "#{epic.group.name} | "
          suffix = "#{epic.title} (#{epic.to_reference})"

          aggregate_failures do
            is_expected.to have_subject [prefix, suffix].compact.join
            is_expected.to have_body_text(group_epic_path(group, epic))
          end
        end

        it 'contains a link to epic author' do
          is_expected.to have_body_text(epic.author_name)
          is_expected.to have_body_text 'created an epic:'
          is_expected.to have_link(epic.to_reference, href: group_epic_url(group, epic))
        end

        it 'contains a link to the epic' do
          is_expected.to have_body_text(epic.to_reference)
        end

        context 'when the epic got deleted before notification' do
          subject { described_class.new_epic_email(recipient.id, 0) }

          it 'does not send email' do
            expect(subject.message).to be_a_kind_of ActionMailer::Base::NullMail
          end
        end
      end

      context 'when the epic changed status' do
        let(:status) { 'reopened' }

        subject { described_class.epic_status_changed_email(recipient.id, epic.id, status, current_user.id) }

        it_behaves_like 'epic notifications with reply' do
          let(:email_body) { "Epic was #{status} by #{current_user.name}" }
        end
      end

      context 'for epic notes' do
        let_it_be_with_reload(:note) { create(:note, project: nil, noteable: epic) }

        let(:note_author) { note.author }

        subject { described_class.note_epic_email(recipient.id, note.id) }

        it_behaves_like 'epic notifications with reply' do
          let(:email_body) { group_epic_path(group, epic, anchor: "note_#{note.id}") }
        end

        it_behaves_like 'a note email'

        context 'when the note is deleted before the email is sent' do
          subject { described_class.note_epic_email(recipient.id, non_existing_record_id) }

          it_behaves_like 'a note email for a deleted note'
        end

        context 'when the recipient is deleted before the email is sent' do
          subject { described_class.note_epic_email(non_existing_record_id, note.id) }

          it_behaves_like 'a note email for a deleted note'

          it 'does not record a sent notification' do
            expect { subject.deliver_now }.not_to change { SentNotification.count }
          end
        end
      end
    end

    describe 'for compliance standards adherence' do
      subject do
        described_class.compliance_standards_adherence_csv_email(
          user: current_user,
          group: group,
          attachment: 'csv_data',
          filename: 'filename.csv'
        )
      end

      it_behaves_like 'an email sent from GitLab'
      it { have_subject "#{group.name} | #{Date.current.iso8601} Standards adherence export" }
      it { is_expected.to have_body_text('Your standards adherence CSV export for the group') }
    end

    describe 'for compliance violations' do
      subject do
        described_class.compliance_violations_csv_email(
          user: current_user,
          group: group,
          attachment: 'csv_data',
          filename: 'filename.csv'
        )
      end

      it_behaves_like 'an email sent from GitLab'
      it { have_subject "#{group.name} | Compliance Violations Export" }
      it { is_expected.to have_body_text('Your Compliance Violations CSV export for the group') }
    end

    describe 'for compliance project frameworks' do
      let_it_be(:fedramp) { create :compliance_framework, name: 'FedRamp', namespace: group }

      subject do
        described_class.compliance_project_frameworks_csv_email(
          user: current_user,
          group: group,
          attachment: "csv_data",
          filename: "filename.csv"
        )
      end

      it_behaves_like 'an email sent from GitLab'
      it { have_subject "#{group.name} | Compliance Project Framework Export" }
      it { is_expected.to have_body_text('Your Compliance Project Frameworks CSV export for the group') }
    end

    describe 'for compliance frameworks' do
      let(:truncated) { false }
      let_it_be(:fedramp) { create :compliance_framework, name: 'FedRamp', namespace: group }

      subject do
        described_class.compliance_frameworks_csv_email(
          user: current_user,
          group: group,
          attachment: "csv_data",
          truncated: truncated,
          filename: "filename.csv"
        )
      end

      it_behaves_like 'an email sent from GitLab'
      it { have_subject "#{group.name} | Compliance Framework Export" }
      it { is_expected.to have_body_text('A compliance frameworks CSV export for the group') }

      context 'with truncated CSV file' do
        let(:truncated) { true }

        it_behaves_like 'an email sent from GitLab'
        it { is_expected.to have_body_text('Note: This report was truncated to adhere to filesize limits of 15 MiB.') }
      end
    end
  end

  describe 'mirror was hard failed' do
    let_it_be(:project) { create(:project, :mirror, :import_hard_failed) }

    subject { described_class.mirror_was_hard_failed_email(project.id, user.id) }

    it_behaves_like 'an email sent from GitLab'
    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like "a user cannot unsubscribe through footer link"
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    it 'has the correct subject and body' do
      is_expected.to have_subject("#{project.name} | Repository mirroring paused")
      is_expected.to have_body_text(project.full_path)
      is_expected.to have_body_text(project_settings_repository_url(project))
    end
  end

  describe 'mirror was disabled' do
    subject { described_class.mirror_was_disabled_email(project.id, user.id, 'deleted_user_name') }

    it_behaves_like 'an email sent from GitLab'
    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like "a user cannot unsubscribe through footer link"
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    it 'has the correct subject and body' do
      is_expected.to have_subject("#{project.name} | Repository mirroring disabled")
      is_expected.to have_body_text(project.full_path)
      is_expected.to have_body_text(project_settings_repository_url(project))
      is_expected.to have_body_text('deleted_user_name')
    end

    context 'when the user was deleted' do
      before do
        user.destroy!
      end

      it 'does not send email' do
        expect(subject.message).to be_a_kind_of ActionMailer::Base::NullMail
      end
    end
  end

  describe 'mirror user changed' do
    let_it_be(:mirror_user) { create(:user) }
    let_it_be(:project) { create(:project, :mirror, mirror_user_id: mirror_user.id) }
    let(:new_mirror_user) { project.team.owners.first }

    subject { described_class.project_mirror_user_changed_email(new_mirror_user.id, mirror_user.name, project.id) }

    it_behaves_like 'an email sent from GitLab'
    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like "a user cannot unsubscribe through footer link"
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    it 'has the correct subject and body' do
      is_expected.to have_subject("#{project.name} | Mirror user changed")
      is_expected.to have_body_text(project.full_path)
    end
  end

  def expect_sender(user)
    sender = subject.header[:from].addrs[0]
    expect(sender.display_name).to eq("#{user.name} (@#{user.username})")
    expect(sender.address).to eq(gitlab_sender)
  end

  shared_examples 'a plain-text email with an unpunctuated URL' do
    it 'includes the URL without trailing punctuation in the plain-text email' do
      body = subject.text_part.body.decoded

      expect(body).to include(url)
      expect(body).not_to match(/#{Regexp.escape(url)}[.,;:!?]/)
    end
  end

  describe 'project secret rotation reminder' do
    let_it_be(:user) { create(:user, email: 'user@example.com') }
    let(:secret_name) { 'DATABASE_PASSWORD' }

    subject { described_class.project_secret_rotation_reminder_email(user.id, project.id, secret_name) }

    it_behaves_like 'an email sent from GitLab'
    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like "a user cannot unsubscribe through footer link"
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    it 'has the correct subject and body' do
      is_expected.to have_subject("#{project.name} | Secret rotation reminder")
      is_expected.to have_body_text(project.name)
      is_expected.to have_body_text(secret_name)
      is_expected.to have_body_text(project_secrets_url(project, anchor: "/DATABASE_PASSWORD/details"))
    end

    it 'contains a link to the project secrets' do
      is_expected.to have_body_text(project_secrets_url(project))
    end

    it_behaves_like 'a plain-text email with an unpunctuated URL' do
      let(:url) { project_secrets_url(project, anchor: "/DATABASE_PASSWORD/details") }
    end
  end

  describe 'group secret rotation reminder' do
    let_it_be(:user) { create(:user, email: 'user@example.com') }
    let(:secret_name) { 'DATABASE_PASSWORD' }

    subject { described_class.group_secret_rotation_reminder_email(user.id, group.id, secret_name) }

    it_behaves_like 'an email sent from GitLab'
    it_behaves_like 'it should not have Gmail Actions links'
    it_behaves_like "a user cannot unsubscribe through footer link"
    it_behaves_like 'appearance header and footer enabled'
    it_behaves_like 'appearance header and footer not enabled'

    it 'has the correct subject and body' do
      is_expected.to have_subject("#{group.name} | Secret rotation reminder")
      is_expected.to have_body_text(group.name)
      is_expected.to have_body_text(secret_name)
      is_expected.to have_body_text(group_secrets_url(group, anchor: "/DATABASE_PASSWORD/details"))
    end

    it 'contains a link to the group secrets' do
      is_expected.to have_body_text(group_secrets_url(group))
    end

    it_behaves_like 'a plain-text email with an unpunctuated URL' do
      let(:url) { group_secrets_url(group, anchor: "/DATABASE_PASSWORD/details") }
    end
  end
end
