# frozen_string_literal: true

require 'spec_helper'

RSpec.describe CiMinutesUsageMailer, feature_category: :hosted_runners do
  include EmailSpec::Matchers

  let(:namespace) { build_stubbed(:group) }
  let(:recipients) { %w[bob@example.com john@example.com] }
  let(:usage_statistics_url) { group_usage_quotas_url(namespace, anchor: 'pipelines-quota-tab') }

  let(:more_minutes_url) do
    ::Gitlab::Utils.add_url_parameters(
      ::Gitlab::Routing.url_helpers.subscription_portal_more_minutes_url,
      gl_namespace_id: namespace.id
    )
  end

  shared_examples 'mail format' do
    it { is_expected.to have_subject subject_text }
    it { is_expected.to bcc_to recipients }
    it { is_expected.to have_body_text group_path(namespace) }
    it { is_expected.to have_body_text body_text }
    it { is_expected.to have_text_part_content("usage statistics: #{usage_statistics_url}") }

    it 'links to usage statistics in the HTML part' do
      html = Nokogiri::HTML5.fragment(mail.html_part.body.decoded)
      link = html.at_css(%(a[href="#{usage_statistics_url}"]))

      expect(link&.text).to eq('usage statistics')
    end
  end

  shared_examples 'group purchase link' do
    it { is_expected.to have_body_text buy_minutes_subscriptions_url(selected_group: namespace.id) }

    context 'on GitLab.com', :saas do
      it { is_expected.to have_body_text more_minutes_url }
      it { is_expected.to have_text_part_content more_minutes_url }
    end
  end

  describe '#notify' do
    let(:subject_text) do
      "Action required: There are no remaining compute minutes for #{namespace.name}"
    end

    let(:body_text) { "has reached its shared runner compute minutes quota" }

    subject(:mail) { described_class.notify(namespace, recipients) }

    context 'when it is a group' do
      it_behaves_like 'mail format'
      it_behaves_like 'group purchase link'
    end

    context 'when it is a personal namespace' do
      it_behaves_like 'mail format' do
        let(:namespace) { build_stubbed(:user_namespace) }
        let(:usage_statistics_url) { profile_usage_quotas_url(anchor: 'pipelines-quota-tab') }

        it { is_expected.to have_body_text more_minutes_url }
      end
    end
  end

  describe '#notify_limit' do
    let(:current_balance) { 2_025 }
    let(:total) { 10_000 }
    let(:percent) { 20.25 }
    let(:stage_percentage) { 25 }

    let(:subject_text) do
      "Action required: Less than #{stage_percentage}% of compute minutes remain for #{namespace.name}"
    end

    let(:body_text) { "has 2,025 / 10,000 (20%) shared runner compute minutes remaining" }

    subject(:mail) do
      described_class.notify_limit(namespace, recipients, current_balance, total, percent, stage_percentage)
    end

    context 'when it is a group' do
      it_behaves_like 'mail format'
      it_behaves_like 'group purchase link'
    end

    context 'when it is a personal namespace' do
      it_behaves_like 'mail format' do
        let(:namespace) { build_stubbed(:user_namespace) }
        let(:usage_statistics_url) { profile_usage_quotas_url(anchor: 'pipelines-quota-tab') }

        it { is_expected.to have_body_text more_minutes_url }
      end
    end
  end
end
