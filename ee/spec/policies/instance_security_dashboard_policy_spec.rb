# frozen_string_literal: true

require 'spec_helper'

RSpec.describe InstanceSecurityDashboardPolicy, feature_category: :vulnerability_management do
  let_it_be(:user) { create(:user) }

  let(:current_user) { user }

  subject { described_class.new(current_user, InstanceSecurityDashboard.new(current_user)) }

  before do
    stub_licensed_features(security_dashboard: true)
  end

  describe 'read_instance_security_dashboard and read_security_resource' do
    let(:permissions) { %i[read_instance_security_dashboard read_security_resource] }

    it { expect_allowed(*permissions) }

    context 'when the user is not logged in' do
      let(:current_user) { nil }

      it { expect_disallowed(*permissions) }
    end
  end

  describe 'create_vulnerability_export, read_cluster and read_cluster_agent' do
    let(:permissions) { %i[create_vulnerability_export read_cluster read_cluster_agent] }

    it { expect_allowed(*permissions) }

    context 'when the security dashboard is not licensed' do
      before do
        stub_licensed_features(security_dashboard: false)
      end

      it { expect_disallowed(*permissions) }
    end

    context 'when the user is not logged in' do
      let(:current_user) { nil }

      it { expect_disallowed(*permissions) }
    end
  end

  describe 'resolve_vulnerability_with_ai' do
    let_it_be_with_reload(:project) { create(:project, namespace: create(:group)) }
    let_it_be(:developer) { create(:user, developer_of: project) }

    let(:current_user) { developer }
    let(:duo_features_enabled) { true }

    before do
      stub_licensed_features(security_dashboard: true, ai_features: true)
      allow_next_instance_of(::Ai::UserAuthorizer) do |authorizer|
        allow(authorizer).to receive(:allowed_to_use?).and_return(true)
      end

      project.project_setting.update!(duo_features_enabled: duo_features_enabled)
      developer.security_dashboard_projects << project
    end

    it { expect_allowed(:resolve_vulnerability_with_ai) }

    context 'when Duo features are disabled for the project' do
      let(:duo_features_enabled) { false }

      it { expect_disallowed(:resolve_vulnerability_with_ai) }
    end

    context 'when the user cannot read security resources' do
      before do
        stub_permissions(read_security_resource: false)
      end

      it { expect_disallowed(:resolve_vulnerability_with_ai) }
    end
  end
end
