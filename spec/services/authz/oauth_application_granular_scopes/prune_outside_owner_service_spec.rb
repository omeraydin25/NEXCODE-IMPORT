# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Authz::OauthApplicationGranularScopes::PruneOutsideOwnerService, feature_category: :permissions do
  let_it_be(:root) { create(:group) }
  let_it_be(:owner) { create(:group, parent: root) }
  let_it_be(:inside_group) { create(:group, parent: owner) }
  let_it_be(:sibling_group) { create(:group, parent: root) }
  let_it_be(:other_root) { create(:group) }
  let_it_be(:moved_group) { create(:group, parent: other_root) }
  let_it_be(:moved_descendant) { create(:group, parent: moved_group) }
  let_it_be(:moved_project) { create(:project, group: other_root) }
  let_it_be(:user) { create(:user) }

  let_it_be_with_reload(:application) { create(:oauth_application, :group_owned, owner: owner, scopes: 'api') }
  let_it_be_with_reload(:grant) { create(:oauth_consent_grant, application: application, user: user) }

  let(:root_namespace_id) { root.id }

  subject(:execute) { described_class.new(root_namespace_id: root_namespace_id).execute }

  def declare(application, namespace = nil)
    create(:oauth_application_granular_scope, application: application, granular_scope: scope_for(namespace))
    application.oauth_application_granular_scopes.reset
    application.save! # syncs the granular marker, as declaring a set does
  end

  def copy_to(grant, namespace = nil)
    create(:oauth_consent_grant_granular_scope, oauth_consent_grant: grant, granular_scope: scope_for(namespace))
  end

  def scope_for(namespace)
    access = namespace ? :selected_memberships : :user
    build(:granular_scope, namespace: namespace, access: access, permissions: ['read_saved_reply'])
  end

  def declared_namespaces(application)
    application.reload.granular_scopes.map(&:namespace)
  end

  def granted_namespaces(grant)
    grant.reload.granular_scopes.map(&:namespace)
  end

  context 'when declared groups and projects moved out of the owning group' do
    before do
      [inside_group, moved_group, moved_descendant, moved_project.project_namespace, nil].each do |namespace|
        declare(application, namespace)
        copy_to(grant, namespace)
      end
    end

    it 'deletes their declared scopes and the copies in consent grants' do
      execute

      expect(declared_namespaces(application)).to contain_exactly(inside_group, nil)
      expect(granted_namespaces(grant)).to contain_exactly(inside_group, nil)
    end

    it 'deletes the scope records the join rows pointed to' do
      expect { execute }.to change { Authz::GranularScope.count }.by(-6)
    end

    it 'keeps the granular marker while a set is still declared' do
      execute

      expect(application.reload.scopes.to_a).to include('granular')
    end
  end

  context 'when every declared scope moved out' do
    before do
      declare(application, moved_group)
    end

    it 'drops the granular marker from the scopes column' do
      execute

      expect(application.reload.scopes.to_a).to eq(['api'])
    end
  end

  context 'when a declared group moved within the root but outside the owning group' do
    before do
      declare(application, sibling_group)
      copy_to(grant, sibling_group)
    end

    it 'deletes it' do
      execute

      expect(declared_namespaces(application)).to be_empty
      expect(granted_namespaces(grant)).to be_empty
    end
  end

  context 'when a grant holds a copy outside the owning group that the declared set no longer has' do
    before do
      declare(application, inside_group)
      copy_to(grant, inside_group)
      copy_to(grant, moved_group)
    end

    it 'deletes the copy' do
      execute

      expect(declared_namespaces(application)).to contain_exactly(inside_group)
      expect(granted_namespaces(grant)).to contain_exactly(inside_group)
    end
  end

  context 'when a failed run deleted the declared set but not every copy' do
    before do
      declare(application, moved_group)
      copy_to(grant, moved_group)
      Authz::OauthApplicationGranularScope.where(application: application).delete_all
    end

    it 'deletes the copies and then drops the granular marker' do
      execute

      expect(granted_namespaces(grant)).to be_empty
      expect(application.reload.scopes.to_a).to eq(['api'])
    end
  end

  context 'when the application declares no granular scopes' do
    before do
      copy_to(grant, moved_group)
    end

    it 'skips its consent grants' do
      execute

      expect(granted_namespaces(grant)).to contain_exactly(moved_group)
    end
  end

  context 'when every declared group is still inside the owning group' do
    before do
      declare(application, inside_group)
      copy_to(grant, inside_group)
    end

    it 'deletes nothing' do
      expect { execute }.not_to change { Authz::GranularScope.count }
    end
  end

  context 'with another application that declares the same namespace' do
    let_it_be_with_reload(:other_application) { create(:oauth_application, :group_owned, owner: other_root) }
    let_it_be(:other_grant) { create(:oauth_consent_grant, application: other_application, user: user) }

    before do
      declare(application, moved_group)
      declare(other_application, moved_group)
      copy_to(other_grant, moved_group)
    end

    it 'leaves that application and its grants alone' do
      execute

      expect(declared_namespaces(other_application)).to contain_exactly(moved_group)
      expect(granted_namespaces(other_grant)).to contain_exactly(moved_group)
    end
  end

  context 'when the root is not a group' do
    let(:root_namespace_id) { create(:user, :with_namespace).namespace_id }

    it 'does nothing' do
      declare(application, moved_group)

      expect { execute }.not_to change { Authz::GranularScope.count }
    end
  end

  context 'when the root no longer exists' do
    let(:root_namespace_id) { non_existing_record_id }

    it 'does nothing' do
      expect { execute }.not_to raise_error
    end
  end
end
