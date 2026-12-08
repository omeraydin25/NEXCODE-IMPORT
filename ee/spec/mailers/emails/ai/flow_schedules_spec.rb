# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Emails::Ai::FlowSchedules, feature_category: :dap_triggers do
  include EmailSpec::Matchers

  let(:project) { build_stubbed(:project) }
  let(:recipient) { build_stubbed(:user) }
  let(:flow_trigger) { build_stubbed(:ai_flow_trigger, project: project) }

  # rubocop:disable RSpec/FactoryBot/AvoidCreate -- needs persisted records to exercise real notification_setting lookup
  shared_examples 'delivers to the group-specific notification email' do
    context 'when the recipient has a group-specific notification email' do
      let_it_be(:group) { create(:group) }
      let_it_be(:project) { create(:project, group: group) }
      let_it_be(:recipient) { create(:user) }
      let_it_be(:group_email) { create(:email, :confirmed, user: recipient, email: 'group-notify@example.com').email }

      before_all do
        create(:notification_setting, user: recipient, source: group, notification_email: group_email)
      end

      it 'delivers to the group-specific notification email' do
        expect(email).to be_delivered_to([group_email])
      end
    end
  end
  # rubocop:enable RSpec/FactoryBot/AvoidCreate

  describe '#ai_flow_schedule_deactivated_email' do
    let(:schedule) do
      build_stubbed(:ai_flow_schedule, :deactivated_by_failures,
        flow_trigger: flow_trigger, project: project, description: 'Nightly run')
    end

    subject(:email) { Notify.ai_flow_schedule_deactivated_email(schedule, recipient) }

    it 'sends mail with expected contents', :aggregate_failures do
      expect(email).to have_subject(/Flow schedule deactivated: Nightly run/)
      expect(email).to be_delivered_to([recipient.notification_email_for(project.group)])
      expect(email).to have_body_text(project.full_name)
      expect(email).to have_body_text(
        "has been deactivated after #{Ai::FlowSchedule::MAX_CONSECUTIVE_FAILURES} consecutive failures")
      expect(email).to have_body_text('Service account is no longer available')
      expect(email).to have_body_text(Gitlab::Routing.url_helpers.project_automate_flow_triggers_url(project))
      expect(email).to have_body_text('AI > Automations')
    end

    context 'when the duo_automations feature flag is disabled' do
      before do
        stub_feature_flags(duo_automations: false)
      end

      it 'names the Triggers menu' do
        expect(email).to have_body_text('AI > Triggers')
      end
    end

    context 'when the recipient is an array' do
      subject(:email) { Notify.ai_flow_schedule_deactivated_email(schedule, [recipient]) }

      it 'raises ArgumentError' do
        expect { email.message }.to raise_error(ArgumentError, /recipient must be a single User/)
      end
    end

    it_behaves_like 'delivers to the group-specific notification email'
  end

  describe '#ai_flow_schedule_quota_exhausted_email' do
    subject(:email) { Notify.ai_flow_schedule_quota_exhausted_email(project, recipient) }

    it 'sends mail with expected contents', :aggregate_failures do
      expect(email).to have_subject(/Scheduled automations are not running in #{project.full_name}/)
      expect(email).to be_delivered_to([recipient.notification_email_for(project.group)])
      expect(email).to have_body_text(project.full_name)
      expect(email).to have_body_text('no GitLab Credits remain for this billing period')
      expect(email).to have_body_text('Scheduled runs start again when credits are available')
      expect(email).to have_body_text(Gitlab::Routing.url_helpers.project_automate_flow_triggers_url(project))
      expect(email).to have_body_text('AI > Automations')
    end

    it 'links the automations page in the HTML part' do
      expect(email).to have_body_text('AI > Automations').in_html_part
      expect(email).to have_body_text(
        Gitlab::Routing.url_helpers.project_automate_flow_triggers_url(project)
      ).in_html_part
    end

    context 'when the duo_automations feature flag is disabled' do
      before do
        stub_feature_flags(duo_automations: false)
      end

      it 'names the Triggers menu' do
        expect(email).to have_body_text('AI > Triggers')
      end
    end

    context 'on GitLab.com' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true)
      end

      it 'says credits are shared across the top-level group' do
        expect(email).to have_body_text(
          "Credits are shared across #{project.root_ancestor.full_name} " \
            "(#{Gitlab::Routing.url_helpers.group_url(project.root_ancestor)})"
        ).in_text_part
      end
    end

    context 'on GitLab Self-Managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it 'says credits are shared across the instance', :aggregate_failures do
        expect(email).to have_body_text('Credits are shared across this GitLab instance')
        expect(email).not_to have_body_text("Credits are shared across #{project.root_ancestor.full_name}")
          .in_text_part
      end
    end

    context 'when the recipient is an array' do
      subject(:email) { Notify.ai_flow_schedule_quota_exhausted_email(project, [recipient]) }

      it 'raises ArgumentError' do
        expect { email.message }.to raise_error(ArgumentError, /recipient must be a single User/)
      end
    end

    it_behaves_like 'delivers to the group-specific notification email'
  end

  describe '#ai_flow_schedule_failure_email' do
    let(:schedule) { build_stubbed(:ai_flow_schedule, flow_trigger: flow_trigger, project: project) }

    subject(:email) { Notify.ai_flow_schedule_failure_email(schedule, recipient) }

    it 'does not send an email' do
      expect(email.message).to be_a(ActionMailer::Base::NullMail)
    end
  end
end
