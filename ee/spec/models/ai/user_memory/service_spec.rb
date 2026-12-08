# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::UserMemory::Service, feature_category: :duo_agent_platform do
  let_it_be(:user) { create(:user, :with_namespace) }
  let_it_be(:group) { create(:group) }
  let_it_be(:organization) { create(:organization) }

  subject(:service) { described_class.new(user) }

  before_all do
    create(:organization_user, organization: organization, user: user)
  end

  describe '#container' do
    let_it_be(:personal_project) { create(:project, namespace: user.namespace) }

    shared_examples 'rejects scopes without group context' do
      it 'returns nil when scope is nil' do
        expect(service.container).to be_nil
      end

      it 'returns nil for a user namespace scope' do
        expect(service.container(user.namespace)).to be_nil
      end

      it 'returns nil for a personal project scope' do
        expect(service.container(personal_project)).to be_nil
      end

      it 'returns nil for an unsupported scope' do
        expect(service.container(user)).to be_nil
      end
    end

    context 'on GitLab.com (SaaS)' do
      before do
        stub_saas_features(gitlab_com_subscriptions: true, gitlab_duo_saas_only: true)
      end

      it_behaves_like 'rejects scopes without group context'

      it 'returns nil for an organization scope' do
        expect(service.container(organization)).to be_nil
      end

      context 'when user is a member of the root group' do
        let_it_be(:subgroup) { create(:group, parent: group) }
        let_it_be(:project) { create(:project, group: subgroup) }

        before_all do
          group.add_developer(user)
        end

        it 'returns the root namespace for a group scope' do
          expect(service.container(group)).to eq(group)
        end

        it 'returns the root ancestor for a subgroup scope' do
          expect(service.container(subgroup)).to eq(group)
        end

        it 'returns the root ancestor for a project scope' do
          expect(service.container(project)).to eq(group)
        end

        it 'returns nil when the feature flag is disabled' do
          stub_feature_flags(duo_user_memory: false)

          expect(service.container(group)).to be_nil
        end

        context 'when user is banned from the root group' do
          # A fresh record, so the loaded namespace_bans do not leak into other examples.
          let(:banned_user) { User.find(user.id) }

          subject(:service) { described_class.new(banned_user) }

          before do
            create(:namespace_ban, namespace: group, user: user)
          end

          it 'returns nil' do
            expect(service.container(group)).to be_nil
          end

          it 'returns nil when the default Duo namespace is the same root group' do
            allow(banned_user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(group)

            expect(service.container(group)).to be_nil
          end
        end
      end

      context 'when user is only a member of a subgroup without projects in a private root group' do
        let_it_be_with_refind(:other_group) { create(:group, :private) }
        let_it_be(:subgroup) { create(:group, :private, parent: other_group) }
        let_it_be(:private_project) do
          create(:project, :private, group: create(:group, :private, parent: other_group))
        end

        before_all do
          subgroup.add_developer(user)
        end

        it 'returns the root namespace for a subgroup scope' do
          expect(service.container(subgroup)).to eq(other_group)
        end

        it 'returns the root namespace for the root group scope' do
          expect(service.container(other_group)).to eq(other_group)
        end

        it 'returns nil for a private project the user cannot read' do
          expect(service.container(private_project)).to be_nil
        end

        context 'when the root group enforces SAML SSO' do
          let_it_be(:saml_provider) { create(:saml_provider, group: other_group, enforced_sso: true) }

          around do |example|
            session = { 'warden.user.user.key' => [[user.id], user.authenticatable_salt] }

            Gitlab::Session.with_session(session) { example.run }
          end

          before do
            stub_licensed_features(group_saml: true)
          end

          it 'returns nil without an SSO session' do
            expect(service.container(other_group)).to be_nil
          end

          it 'returns the root namespace with an SSO session' do
            Gitlab::Auth::GroupSaml::SsoEnforcer.new(saml_provider).update_session

            expect(service.container(other_group)).to eq(other_group)
          end
        end

        context 'when the root group restricts IP addresses' do
          before do
            stub_licensed_features(group_ip_restriction: true)
            allow(Gitlab::IpAddressState).to receive(:current).and_return('192.168.0.2')
          end

          it 'returns nil from a disallowed IP address' do
            create(:ip_restriction, group: other_group, range: '10.0.0.0/8')

            expect(service.container(other_group)).to be_nil
          end

          it 'returns the root namespace from an allowed IP address' do
            create(:ip_restriction, group: other_group, range: '192.168.0.0/24')

            expect(service.container(other_group)).to eq(other_group)
          end
        end
      end

      context 'when user is an indirect member through a project' do
        let_it_be(:indirect_group) { create(:group) }
        let_it_be(:project) { create(:project, group: indirect_group) }

        before_all do
          project.add_developer(user)
        end

        it 'returns nil without Duo access through the root group' do
          expect(service.container(project)).to be_nil
        end

        context 'with a Duo seat in the root group' do
          before_all do
            purchase = create(:gitlab_subscription_add_on_purchase, namespace: indirect_group)
            create(:gitlab_subscription_user_add_on_assignment, user: user, add_on_purchase: purchase)
          end

          it 'returns the root namespace' do
            expect(service.container(project)).to eq(indirect_group)
          end
        end
      end

      it 'returns nil for a public group the user is not a member of' do
        expect(service.container(create(:group, :public))).to be_nil
      end

      it 'returns nil for a private group the user cannot read' do
        expect(service.container(create(:group, :private))).to be_nil
      end

      it 'returns nil when the default Duo namespace is an unrelated group' do
        allow(user.user_preference).to receive(:duo_default_namespace_with_fallback).and_return(create(:group))

        expect(service.container(create(:group, :public))).to be_nil
      end
    end

    context 'on self-managed' do
      let_it_be(:org_group) { create(:group, :private, organization: organization) }
      let_it_be(:org_project) { create(:project, group: org_group) }
      let_it_be(:other_organization) { create(:organization) }

      before do
        stub_saas_features(gitlab_com_subscriptions: false)
      end

      it_behaves_like 'rejects scopes without group context'

      context 'when user can read the scope' do
        before_all do
          org_group.add_developer(user)
        end

        it 'returns the organization of a group scope' do
          expect(service.container(org_group)).to eq(organization)
        end

        it 'returns the organization of a project scope' do
          expect(service.container(org_project)).to eq(organization)
        end

        it 'returns nil when the feature flag is disabled' do
          stub_feature_flags(duo_user_memory: false)

          expect(service.container(org_group)).to be_nil
        end
      end

      it 'returns the organization for an organization scope the user belongs to' do
        expect(service.container(organization)).to eq(organization)
      end

      it 'returns nil for an organization scope the user does not belong to' do
        expect(service.container(other_organization)).to be_nil
      end

      it 'returns the organization of a public group the user is not a member of' do
        public_group = create(:group, :public, organization: organization)

        expect(service.container(public_group)).to eq(organization)
      end

      it 'returns nil for a public group in an organization the user does not belong to' do
        public_group = create(:group, :public, organization: other_organization)

        expect(service.container(public_group)).to be_nil
      end

      it 'returns nil for a private group the user cannot read' do
        expect(service.container(org_group)).to be_nil
      end

      it 'returns nil for a private project the user cannot read' do
        expect(service.container(org_project)).to be_nil
      end
    end
  end

  describe '#find' do
    before_all do
      group.add_developer(user)
    end

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
    end

    it 'returns the memory record for the scope' do
      memory = create(:namespace_ai_user_memory, user: user, namespace: group, content: 'my preferences')

      expect(service.find(group)).to eq(memory)
    end

    it 'returns nil when no container can be resolved' do
      expect(service.find).to be_nil
    end

    it 'returns nil when the feature flag is disabled' do
      stub_feature_flags(duo_user_memory: false)
      create(:namespace_ai_user_memory, user: user, namespace: group, content: 'my preferences')

      expect(service.find(group)).to be_nil
    end
  end

  describe '#read' do
    before_all do
      group.add_developer(user)
    end

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
    end

    context 'when feature flag is enabled' do
      it 'returns the memory content for the scope' do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'my preferences')

        expect(service.read(group)).to eq('my preferences')
      end

      it 'returns nil when no memory record exists' do
        expect(service.read(group)).to be_nil
      end

      it 'returns nil when no container can be resolved' do
        expect(service.read).to be_nil
      end
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it 'returns nil' do
        create(:namespace_ai_user_memory, user: user, namespace: group, content: 'my preferences')

        expect(service.read(group)).to be_nil
      end
    end

    context 'on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        allow(group).to receive(:organization).and_return(organization)
      end

      it 'returns organization memory content' do
        create(:organization_ai_user_memory, user: user, organization: organization, content: 'org prefs')

        expect(service.read(group)).to eq('org prefs')
      end
    end
  end

  describe '#write!' do
    before_all do
      group.add_developer(user)
    end

    before do
      stub_saas_features(gitlab_com_subscriptions: true)
    end

    it 'creates a new memory record' do
      expect { service.write!(group, 'new memory') }
        .to change { Ai::NamespaceUserMemory.count }.by(1)

      expect(Ai::NamespaceUserMemory.last.content).to eq('new memory')
    end

    it 'updates an existing memory record' do
      create(:namespace_ai_user_memory, user: user, namespace: group, content: 'old')

      expect { service.write!(group, 'new') }
        .not_to change { Ai::NamespaceUserMemory.count }

      expect(Ai::NamespaceUserMemory.last.content).to eq('new')
    end

    it 'deletes the memory when content is nil' do
      create(:namespace_ai_user_memory, user: user, namespace: group, content: 'to delete')

      expect { service.write!(group, nil) }
        .to change { Ai::NamespaceUserMemory.count }.by(-1)
    end

    it 'raises when scope is nil' do
      expect { service.write!(nil, 'content') }.to raise_error(ArgumentError, /scope is required/)
    end

    it 'raises when container cannot be resolved' do
      user_namespace = create(:user_namespace, owner: user)

      expect { service.write!(user_namespace, 'content') }
        .to raise_error(ArgumentError, /unable to resolve memory container/)
    end

    context 'when feature flag is disabled' do
      before do
        stub_feature_flags(duo_user_memory: false)
      end

      it 'raises ArgumentError' do
        expect { service.write!(group, 'content') }.to raise_error(ArgumentError, /feature flag is disabled/)
      end
    end

    context 'when a concurrent insert causes RecordNotUnique' do
      it 'retries once, finds the existing row, and updates it' do
        existing = create(:namespace_ai_user_memory, user: user, namespace: group, content: 'concurrent')

        call_count = 0
        allow(service).to receive(:scoped_relation).and_wrap_original do |original, *args|
          call_count += 1
          relation = original.call(*args)

          if call_count == 1
            record = Ai::NamespaceUserMemory.new(user: user, namespace: group)
            allow(record).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique)
            allow(relation).to receive(:find_or_initialize_by).and_return(record)
          end

          relation
        end

        service.write!(group, 'wins')

        expect(call_count).to eq(2)
        expect(existing.reload.content).to eq('wins')
      end

      it 're-raises after one retry' do
        call_count = 0
        allow(service).to receive(:scoped_relation).and_wrap_original do |original, *args|
          call_count += 1
          relation = original.call(*args)
          record = Ai::NamespaceUserMemory.new(user: user, namespace: group)
          allow(record).to receive(:save!).and_raise(ActiveRecord::RecordNotUnique)
          allow(relation).to receive(:find_or_initialize_by).and_return(record)
          relation
        end

        expect { service.write!(group, 'content') }.to raise_error(ActiveRecord::RecordNotUnique)
        expect(call_count).to eq(2)
      end
    end

    context 'when a concurrent insert causes RecordInvalid from uniqueness validation' do
      it 'retries once' do
        existing = create(:namespace_ai_user_memory, user: user, namespace: group, content: 'concurrent')

        call_count = 0
        allow(service).to receive(:scoped_relation).and_wrap_original do |original, *args|
          call_count += 1
          relation = original.call(*args)

          if call_count == 1
            record = Ai::NamespaceUserMemory.new(user: user, namespace: group, content: 'race')
            record.errors.add(:user_id, :taken)
            error = ActiveRecord::RecordInvalid.new(record)
            allow(relation).to receive(:find_or_initialize_by).and_return(record)
            allow(record).to receive(:save!).and_raise(error)
          end

          relation
        end

        service.write!(group, 'wins')

        expect(call_count).to eq(2)
        expect(existing.reload.content).to eq('wins')
      end
    end

    it 'raises on invalid content' do
      long_content = 'a' * (Ai::UserMemoryable::MAX_CONTENT_LENGTH + 1)
      expect { service.write!(group, long_content) }.to raise_error(ActiveRecord::RecordInvalid)
    end

    context 'on self-managed' do
      before do
        stub_saas_features(gitlab_com_subscriptions: false)
        allow(group).to receive(:organization).and_return(organization)
      end

      it 'creates a record in the organization table' do
        expect { service.write!(group, 'org memory') }
          .to change { Ai::OrganizationUserMemory.count }.by(1)

        expect(Ai::OrganizationUserMemory.last.content).to eq('org memory')
      end

      it 'updates an existing organization memory' do
        create(:organization_ai_user_memory, user: user, organization: organization, content: 'old')

        expect { service.write!(group, 'updated') }
          .not_to change { Ai::OrganizationUserMemory.count }

        expect(Ai::OrganizationUserMemory.last.content).to eq('updated')
      end

      it 'deletes organization memory when content is nil' do
        create(:organization_ai_user_memory, user: user, organization: organization, content: 'to delete')

        expect { service.write!(group, nil) }
          .to change { Ai::OrganizationUserMemory.count }.by(-1)
      end
    end
  end
end
