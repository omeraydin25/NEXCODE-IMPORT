# frozen_string_literal: true
require 'spec_helper'

RSpec.describe DeploymentPolicy, feature_category: :continuous_delivery do
  using RSpec::Parameterized::TableSyntax

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :repository, group: group) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:reporter) { create(:user, reporter_of: project) }
  let_it_be(:operator_group) { create(:group, developers: reporter) }

  let(:user) { maintainer }

  let_it_be(:environment) { create(:environment, project: project) }
  let_it_be_with_reload(:deployment) { create(:deployment, environment: environment, project: project) }

  subject { described_class.new(user, deployment) }

  before do
    stub_licensed_features(protected_environments: true)
  end

  context 'when the user is allowed to deploy' do
    let!(:protected_environment) do
      create(:protected_environment, name: environment.name, project: project, authorize_user_to_deploy: user)
    end

    it { expect_allowed(:delete_deployment) }

    context 'when user is developer' do
      let(:user) { developer }

      it { expect_disallowed(:delete_deployment) }
    end
  end

  context 'when maintainers are allowed to deploy and approve' do
    let_it_be(:protected_environment) do
      create(
        :protected_environment,
        :maintainers_can_deploy,
        name: environment.name,
        project: project
      )
    end

    let_it_be(:approval_rule) do
      create(
        :protected_environment_approval_rule,
        access_level: Gitlab::Access::MAINTAINER,
        protected_environment: protected_environment
      )
    end

    it { expect_allowed(:approve_deployment) }

    context 'when user is developer' do
      let(:user) { developer }

      it { expect_disallowed(:approve_deployment) }
    end
  end

  context 'when specific group is allowed to approve' do
    let_it_be(:protected_environment) do
      create(:protected_environment, :maintainers_can_deploy, name: environment.name, project: project)
    end

    let_it_be(:approval_rule) do
      create(:protected_environment_approval_rule, group: operator_group, protected_environment: protected_environment)
    end

    let(:user) { reporter }

    it { expect_allowed(:approve_deployment) }

    context 'when user is developer' do
      let(:user) { developer }

      it { expect_disallowed(:approve_deployment) }
    end
  end

  context 'when the user is not allowed to deploy' do
    let_it_be(:protected_environment) do
      create(:protected_environment, name: environment.name, project: project, authorize_user_to_deploy: create(:user))
    end

    it { expect_disallowed(:delete_deployment) }
  end

  it 'delegates to the project policy' do
    deployment = build_stubbed(:deployment, project: build_stubbed(:project))

    expect(described_class.new(build_stubbed(:user), deployment)).to delegate_to(ProjectPolicy)
  end
end
