# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'admin/application_settings/security_and_compliance.html.haml', feature_category: :software_composition_analysis do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:user) { build_stubbed(:admin) }
  # `freeze: false` is required in this spec: one or more `let_it_be` subjects
  # cannot be frozen by default (deep_freeze traversal failure, a non-AR
  # subject, or an in-memory mutation that survives reload/refind). Do not
  # drop these opt-outs or convert them to `let_it_be_with_reload`/`refind`
  # (see gitlab-org/gitlab#602925).
  let_it_be(:app_settings, freeze: false) { build(:application_setting) }

  subject { rendered }

  before do
    assign(:application_setting, app_settings)
    allow(view).to receive(:current_user).and_return(user)
    allow(app_settings).to receive(:ai_audit_events_streaming_enabled).and_return(true)

    stub_licensed_features(secret_push_protection: feature_available)
  end

  shared_examples 'renders secret push protection setting' do
    it 'renders the secret detection settings section' do
      render

      expect(rendered).to have_css('[data-testid="admin-secret-detection-settings"]')
    end
  end

  shared_examples 'does not render secret push protection setting' do
    it 'does not render the secret detection settings section' do
      render

      expect(rendered).not_to have_css('[data-testid="admin-secret-detection-settings"]')
    end
  end

  describe 'feature available' do
    let(:feature_available) { true }

    it_behaves_like 'renders secret push protection setting'
  end

  describe 'feature not available' do
    let(:feature_available) { false }

    it_behaves_like 'does not render secret push protection setting'
  end

  describe 'VAC projects section' do
    let(:feature_available) { false }

    context 'when instance is GitLab Dedicated' do
      before do
        app_settings.gitlab_dedicated_instance = true
        stub_application_setting(gitlab_dedicated_instance: true)
      end

      it 'renders the VAC projects section' do
        render

        expect(rendered).to have_css('[data-testid="admin-vac-projects-settings"]')
        expect(rendered).to have_content('VAC')
      end
    end

    context 'when instance is not GitLab Dedicated' do
      before do
        app_settings.gitlab_dedicated_instance = false
        stub_application_setting(gitlab_dedicated_instance: false)
      end

      it 'does not render the VAC projects section' do
        render

        expect(rendered).not_to have_css('[data-testid="admin-vac-projects-settings"]')
        expect(rendered).not_to have_content('VAC projects')
      end
    end
  end

  describe 'dependency firewall section', feature_category: :dependency_firewall do
    let(:feature_available) { false }

    context 'when the setting is available' do
      before do
        stub_licensed_features(dependency_firewall: true)
      end

      it 'renders the dependency firewall section' do
        render

        expect(rendered).to have_css('[data-testid="admin-dependency-firewall-settings"]')
      end

      it 'marks the feature as beta with the Pajamas experiment badge', :aggregate_failures do
        render

        badge = Capybara.string(rendered).find('[data-testid="admin-dependency-firewall-settings"] .gl-badge',
          text: s_('BetaBadge|Beta'))

        expect(badge['data-toggle']).to eq('popover')
        expect(badge['data-title']).to eq(s_("BetaBadge|What's a beta?"))
      end

      it 'keeps the badge out of the heading, so selecting it does not toggle the section' do
        render

        expect(rendered).to have_no_css(
          '[data-testid="admin-dependency-firewall-settings"] .js-settings-toggle .gl-badge'
        )
      end
    end

    context 'when the setting is unavailable' do
      before do
        stub_licensed_features(dependency_firewall: false)
      end

      it 'does not render the dependency firewall section' do
        render

        expect(rendered).not_to have_css('[data-testid="admin-dependency-firewall-settings"]')
      end
    end
  end

  describe 'AI Governance section', feature_category: :ai_governance do
    let(:feature_available) { false }

    it 'renders the section with the billing alert and the settings app', :aggregate_failures do
      render

      expect(rendered).to have_css('[data-testid="admin-ai-governance-settings"]')
      expect(rendered).to have_css('[data-testid="ai-governance-billing-alert"]',
        text: 'AI Governance is free during public beta.')
      expect(rendered).to have_css(
        '#js-ai-governance-settings[data-param-key="application_setting"][data-lock-label="Enforce for all groups"]'
      )
      expect(rendered).to have_css('#js-ai-governance-settings[data-ai-audit-events-streaming-enabled="true"]')
    end

    context 'when the ai_governance_settings_page feature flag is disabled' do
      before do
        stub_feature_flags(ai_governance_settings_page: false)
      end

      it 'does not render the section' do
        render

        expect(rendered).not_to have_css('[data-testid="admin-ai-governance-settings"]')
      end
    end
  end
end
