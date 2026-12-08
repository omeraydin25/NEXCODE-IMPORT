# frozen_string_literal: true

RSpec.shared_examples 'a dast on-demand scan policy' do
  let_it_be(:group, freeze: false) { create(:group) }
  let_it_be(:project, freeze: false) { create(:project, group: group) }
  let_it_be(:user, freeze: false) { create(:user) }

  subject { described_class.new(user, record) }

  before do
    stub_licensed_features(security_on_demand_scans: true)
  end

  describe 'dast on-demand policies' do
    let(:permissions) { [:create_on_demand_dast_scan, :edit_on_demand_dast_scan, :read_on_demand_dast_scan] }

    context 'when a user does not have access to the project' do
      it { expect_disallowed(*permissions) }
    end

    context 'when the user is a guest' do
      before do
        project.add_guest(user)
      end

      it { expect_disallowed(*permissions) }
    end

    context 'when the user is a reporter' do
      before do
        project.add_reporter(user)
      end

      it { expect_disallowed(*permissions) }
    end

    context 'when the user is a developer' do
      before do
        project.add_developer(user)
      end

      it { expect_allowed(*permissions) }
    end

    context 'when the user is a maintainer' do
      before do
        project.add_maintainer(user)
      end

      it { expect_allowed(*permissions) }
    end

    context 'when the user is an owner' do
      before do
        group.add_owner(user)
      end

      it { expect_allowed(*permissions) }
    end

    context 'when the user is an auditor' do
      let(:user) { create(:user, :auditor) }
      let(:disallowed_permissions) { [:create_on_demand_dast_scan, :edit_on_demand_dast_scan] }
      let(:allowed_permissions) { [:read_on_demand_dast_scan] }

      it { expect_disallowed(*disallowed_permissions) }
      it { expect_allowed(*allowed_permissions) }
    end

    context 'when the user is allowed' do
      before do
        project.add_developer(user)
      end

      context 'when on demand scan licensed feature is not available' do
        let(:project) { create(:project, group: group) } # allows license stub to work correctly

        before do
          stub_licensed_features(security_on_demand_scans: false)
        end

        it { expect_disallowed(*permissions) }
      end
    end
  end
end
