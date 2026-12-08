# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Security::ScanPolicy, feature_category: :vulnerability_management do
  it { expect(described_class.new(build_stubbed(:user), build_stubbed(:security_scan))).to delegate_to(ProjectPolicy) }

  describe 'read_scan' do
    let_it_be(:scan) { create(:security_scan) }
    let_it_be(:user) { create(:user, developer_of: scan.project) }

    subject(:policy) { described_class.new(user, scan) }

    before do
      stub_licensed_features(security_dashboard: true)
    end

    it { expect_allowed(:read_scan) }

    context 'when the user cannot read_security_resource' do
      before do
        stub_permissions(read_security_resource: false)
      end

      it { expect_disallowed(:read_scan) }
    end
  end
end
