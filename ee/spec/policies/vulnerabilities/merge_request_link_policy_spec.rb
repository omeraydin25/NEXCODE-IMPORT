# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Vulnerabilities::MergeRequestLinkPolicy, feature_category: :vulnerability_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:user) { create(:user, developer_of: project) }
  let_it_be(:vulnerability) { create(:vulnerability, project: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let(:link) do
    build(:vulnerabilities_merge_request_link, vulnerability: vulnerability, merge_request: merge_request)
  end

  subject(:policy) { described_class.new(user, link) }

  it { is_expected.to delegate_to(ProjectPolicy) }

  context 'without a vulnerability' do
    let(:vulnerability) { nil }

    it { expect_disallowed(:admin_vulnerability_merge_request_link, :read_vulnerability_merge_request_link) }
  end

  describe 'read_vulnerability_merge_request_link' do
    context 'when the user can read the merge request' do
      it { expect_allowed(:read_vulnerability_merge_request_link) }
    end

    context 'when the user cannot read the merge request' do
      let(:merge_request) { create(:merge_request, source_project: create(:project, :private)) }

      it { expect_disallowed(:read_vulnerability_merge_request_link) }
    end
  end
end
