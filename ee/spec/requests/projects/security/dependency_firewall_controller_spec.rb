# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Projects::Security::DependencyFirewallController, :saas_dependency_firewall,
  feature_category: :dependency_firewall do
  let_it_be_with_reload(:group) { create(:group) }
  let_it_be(:project) { create(:project, group: group) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:guest) { create(:user, guest_of: project) }
  let_it_be(:non_member) { create(:user) }

  let(:current_user) { developer }

  before do
    stub_licensed_features(security_orchestration_policies: true, dependency_firewall: true)
    group.namespace_settings.update!(dependency_firewall_enabled: true)
    sign_in(current_user) if current_user
  end

  subject(:request_show) { get project_security_dependency_firewall_path(project) }

  shared_examples 'showing the dashboard' do
    it 'renders the dashboard', :aggregate_failures do
      request_show

      expect(response).to have_gitlab_http_status(:ok)
      expect(response.body).to include('js-dependency-firewall-dashboard')
    end
  end

  shared_examples 'hiding the dashboard' do
    it 'returns 404' do
      request_show

      expect(response).to have_gitlab_http_status(:not_found)
    end
  end

  describe 'authorization' do
    context 'with a developer' do
      it_behaves_like 'showing the dashboard'
    end

    # Developer is the minimum role: widening the ability to Reporter or Guest
    # has to fail one of these two.
    context 'with a reporter' do
      let(:current_user) { reporter }

      it_behaves_like 'hiding the dashboard'
    end

    context 'with a guest' do
      let(:current_user) { guest }

      it_behaves_like 'hiding the dashboard'
    end

    context 'with a non-member' do
      let(:current_user) { non_member }

      it_behaves_like 'hiding the dashboard'
    end

    context 'with an anonymous user' do
      let(:current_user) { nil }

      it 'redirects to the sign-in page', :aggregate_failures do
        request_show

        expect(response).to have_gitlab_http_status(:found)
        expect(response).to redirect_to(new_user_session_path)
      end
    end
  end

  describe 'new policy button' do
    before do
      allow(Ability).to receive(:allowed?).and_call_original
    end

    it 'links to the dependency firewall policy editor with the dashboard return path' do
      request_show

      dashboard = Nokogiri::HTML.parse(response.body).at_css('#js-dependency-firewall-dashboard')

      expect(dashboard['data-new-policy-path']).to eq(
        new_project_security_policy_path(
          project,
          type: 'dependency_firewall_policy',
          continue: { to: project_security_dependency_firewall_path(project) }
        )
      )
    end

    context 'when the user can create security policies' do
      before do
        allow(Ability).to receive(:allowed?).with(current_user, :create_security_policy, project).and_return(true)
      end

      it 'enables the new policy button' do
        request_show

        expect(response.body).to include('data-disable-new-policy="false"')
      end
    end

    context 'when the user cannot create security policies' do
      before do
        allow(Ability).to receive(:allowed?).with(current_user, :create_security_policy, project).and_return(false)
      end

      it 'disables the new policy button' do
        request_show

        expect(response.body).to include('data-disable-new-policy="true"')
      end
    end
  end

  describe 'package rules tab' do
    context 'when the access and package version flags are enabled for the top-level group' do
      before do
        stub_feature_flags(dependency_firewall_access: group, dependency_firewall_package_version: group)
      end

      it 'enables the package rules tab' do
        request_show

        expect(response.body).to include('data-package-rules-enabled="true"')
      end
    end

    context 'when the package version flag is enabled only for another group' do
      before do
        stub_feature_flags(dependency_firewall_access: group, dependency_firewall_package_version: create(:group))
      end

      it 'disables the package rules tab' do
        request_show

        expect(response.body).to include('data-package-rules-enabled="false"')
      end
    end

    context 'when the package version flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: group, dependency_firewall_package_version: false)
      end

      it 'disables the package rules tab' do
        request_show

        expect(response.body).to include('data-package-rules-enabled="false"')
      end
    end
  end

  describe 'availability' do
    context 'when the dependency_firewall_access feature flag is disabled' do
      before do
        stub_feature_flags(dependency_firewall_access: false)
      end

      it_behaves_like 'hiding the dashboard'
    end

    context 'when the dependency firewall is not licensed' do
      before do
        stub_licensed_features(security_orchestration_policies: true, dependency_firewall: false)
      end

      it_behaves_like 'hiding the dashboard'
    end

    context 'when the dependency firewall is disabled for the root namespace' do
      before do
        group.namespace_settings.update!(dependency_firewall_enabled: false)
      end

      it_behaves_like 'hiding the dashboard'
    end
  end
end
