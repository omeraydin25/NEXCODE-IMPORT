# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::IssueLinkPolicy, feature_category: :vulnerability_management do
  let(:vulnerability_issue_link) { build(:vulnerabilities_issue_link, vulnerability: vulnerability, issue: issue) }

  let_it_be(:user) { create(:user) }
  let_it_be_with_reload(:project) { create(:project, :private) }
  let_it_be(:vulnerability) { create(:vulnerability, project: project) }
  let_it_be(:issue) { create(:issue, project: project) }

  subject { described_class.new(user, vulnerability_issue_link) }

  it { is_expected.to delegate_to(ProjectPolicy) }

  describe ':admin_vulnerability_issue_link' do
    before_all do
      project.add_developer(user)
    end

    before do
      stub_licensed_features(security_dashboard: true)
    end

    it { expect_allowed(:admin_vulnerability_issue_link) }

    context 'when the issue belongs to another project' do
      let_it_be(:issue) { create(:issue) }

      it { expect_allowed(:admin_vulnerability_issue_link) }
    end

    context 'when the vulnerability is missing' do
      let_it_be(:vulnerability) { nil }

      it { expect_disallowed(:admin_vulnerability_issue_link) }
    end
  end

  describe ':read_issue_link' do
    before do
      allow(issue).to receive(:readable_by?).with(user).and_return(issue_readable)
    end

    context 'when the user can read the issue' do
      let(:issue_readable) { true }

      it { expect_allowed(:read_issue_link) }
    end

    context 'when the user cannot read the issue' do
      let(:issue_readable) { false }

      it { expect_disallowed(:read_issue_link) }
    end
  end
end
