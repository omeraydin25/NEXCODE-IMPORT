# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ProtectedRef, feature_category: :source_code_management do
  let_it_be(:project, freeze: false) { create(:project) }

  describe '.for_project' do
    let_it_be(:other_project, freeze: false) { create(:project) }
    let_it_be(:protected_branch) { create(:protected_branch, project: project) }
    let_it_be(:other_protected_branch) { create(:protected_branch, project: other_project) }

    it 'returns only the protected refs of the given project' do
      expect(ProtectedBranch.for_project(project)).to contain_exactly(protected_branch)
    end
  end

  describe '.access_levels_for_ref' do
    let_it_be(:production) { create(:protected_branch, :developers_can_push, project: project, name: 'production') }
    let_it_be(:feature) { create(:protected_branch, :no_one_can_push, project: project, name: 'feature/*') }
    let_it_be(:staging) { create(:protected_branch, :maintainers_can_push, project: project, name: 'staging') }

    it 'returns the access levels of the given action for protected refs matching the ref' do
      access_levels = ProtectedBranch.access_levels_for_ref('production', action: :push)

      expect(access_levels).to match_array(production.push_access_levels)
    end

    it 'returns access levels of every matching protected ref' do
      create(:protected_branch, :maintainers_can_push, project: project, name: '*')

      access_levels = ProtectedBranch.for_project(project).access_levels_for_ref('feature/foo', action: :push)

      expect(access_levels.map(&:access_level)).to contain_exactly(
        Gitlab::Access::NO_ACCESS, Gitlab::Access::MAINTAINER
      )
    end

    it 'returns an empty array when no protected ref matches' do
      expect(ProtectedBranch.access_levels_for_ref('unprotected', action: :push)).to eq([])
    end

    it 'uses the given protected refs instead of querying the database' do
      access_levels = ProtectedBranch.access_levels_for_ref(
        'staging', action: :push, protected_refs: [production]
      )

      expect(access_levels).to be_empty
    end
  end

  describe '.developers_can?' do
    let_it_be(:developers_can_push) do
      create(:protected_branch, :developers_can_push, project: project, name: 'developers-push')
    end

    let_it_be(:maintainers_can_push) do
      create(:protected_branch, :maintainers_can_push, project: project, name: 'maintainers-push')
    end

    let_it_be(:developers_can_merge) do
      create(:protected_branch, :developers_can_merge, project: project, name: 'developers-merge')
    end

    it 'is true when a matching protected ref grants the action to developers' do
      expect(ProtectedBranch.developers_can?(:push, 'developers-push')).to be(true)
    end

    it 'is false when the matching protected ref requires a higher access level' do
      expect(ProtectedBranch.developers_can?(:push, 'maintainers-push')).to be(false)
    end

    it 'is false when the access level only applies to a different action' do
      expect(ProtectedBranch.developers_can?(:push, 'developers-merge')).to be(false)
    end

    it 'is false when no protected ref matches' do
      expect(ProtectedBranch.developers_can?(:push, 'unprotected')).to be(false)
    end

    it 'uses the given protected refs instead of querying the database' do
      protected_refs = [maintainers_can_push]

      expect(ProtectedBranch.developers_can?(:push, 'developers-push', protected_refs: protected_refs)).to be(false)
    end
  end

  describe '.protected_ref_accessible_to?' do
    let_it_be(:developer) { create(:user, developer_of: project) }
    let_it_be(:maintainer) { create(:user, maintainer_of: project) }

    let_it_be(:developers_tag) { create(:protected_tag, :developers_can_create, project: project, name: 'dev-*') }
    let_it_be(:maintainers_tag) { create(:protected_tag, :maintainers_can_create, project: project, name: 'v*') }

    subject(:accessible) do
      ProtectedTag.protected_ref_accessible_to?(ref, user, project: project, action: :create)
    end

    context 'when a matching protected ref grants access to the user' do
      let(:ref) { 'dev-1' }
      let(:user) { developer }

      it { is_expected.to be(true) }
    end

    context 'when a matching protected ref requires a higher access level than the user has' do
      let(:ref) { 'v1.0' }
      let(:user) { developer }

      it { is_expected.to be(false) }
    end

    context 'when the user has the access level required by the matching protected ref' do
      let(:ref) { 'v1.0' }
      let(:user) { maintainer }

      it { is_expected.to be(true) }
    end

    context 'when no protected ref matches' do
      let(:ref) { 'unprotected' }
      let(:user) { maintainer }

      it { is_expected.to be(false) }
    end

    context 'when protected refs are given' do
      let(:ref) { 'dev-1' }
      let(:user) { developer }

      it 'only considers the given protected refs' do
        expect(
          ProtectedTag.protected_ref_accessible_to?(
            ref, user, project: project, action: :create, protected_refs: [maintainers_tag]
          )
        ).to be(false)
      end
    end
  end
end
