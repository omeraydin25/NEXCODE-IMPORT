# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PathLockPolicy, feature_category: :source_code_management do
  let_it_be(:project) { create(:project) }
  let_it_be(:maintainer) { create(:user, maintainer_of: project) }
  let_it_be(:developer) { create(:user, developer_of: project) }
  let_it_be(:non_member) { create(:user) }

  let_it_be(:developer_path_lock) { create(:path_lock, user: developer, project: project) }
  let_it_be(:non_member_path_lock) { create(:path_lock, user: non_member, project: project) }

  subject(:policy) { described_class.new(user, path_lock) }

  it { expect(described_class).to delegate_to(ProjectPolicy) }

  describe 'delete_path_lock' do
    context 'when a project member created the lock' do
      let(:user) { developer }
      let(:path_lock) { developer_path_lock }

      it { expect_allowed(:delete_path_lock) }
    end

    context 'when a non-member created the lock' do
      let(:user) { non_member }
      let(:path_lock) { non_member_path_lock }

      it { expect_disallowed(:delete_path_lock) }
    end

    context 'when a project member did not create the lock' do
      let(:user) { developer }
      let(:path_lock) { non_member_path_lock }

      it { expect_disallowed(:delete_path_lock) }
    end

    context 'when a maintainer did not create the lock' do
      let(:user) { maintainer }
      let(:path_lock) { non_member_path_lock }

      it { expect_allowed(:delete_path_lock) }
    end
  end
end
