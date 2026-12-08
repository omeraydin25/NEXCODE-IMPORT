# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::ResolveUnitUsersService, :saas, feature_category: :value_stream_management do
  let_it_be(:tenant) { create(:group_with_plan, plan: :ultimate_plan) }
  let_it_be(:hierarchy) { create(:workforce_hierarchy, group: tenant) }
  let_it_be(:root) { create(:workforce_unit, hierarchy: hierarchy) }
  let_it_be(:child) { create(:workforce_unit, parent: root) }
  let_it_be(:sibling) { create(:workforce_unit, parent: root) }
  let_it_be(:other_root) { create(:workforce_unit, hierarchy: hierarchy) }
  let_it_be(:user) { create(:user, maintainer_of: tenant) }

  let_it_be(:root_member) { member_of(root) }
  let_it_be(:child_member) { member_of(child) }
  let_it_be(:sibling_member) { member_of(sibling) }
  let_it_be(:other_member) { member_of(other_root) }
  let_it_be(:unmatched_member) do
    create(:workforce_unit_membership, unit: child,
      person: create(:workforce_person, :unmatched, hierarchy: hierarchy))
  end

  let(:units) { [child] }

  let(:organization) { tenant.organization }
  let(:token_authorizer) { nil }

  subject(:result) { resolve(user, units) }

  def resolve(resolving_user, resolved_units, **options)
    options = { organization: organization, token_authorizer: token_authorizer }.merge(options)

    described_class.new(resolving_user, resolved_units.map(&:to_global_id), **options).execute
  end

  def member_of(unit)
    person = create(:workforce_person, :matched, hierarchy: unit.hierarchy)
    create(:workforce_unit_membership, unit: unit, person: person)
    person.user
  end

  before do
    stub_feature_flags(workforce_unit_filter: true)
    stub_licensed_features(workforce_hierarchies: true)
    stub_saas_features(workforce_hierarchies: true)
  end

  it 'returns the matched users of the unit' do
    expect(result.payload[:user_ids]).to contain_exactly(child_member.id)
  end

  context 'with a unit that has descendants' do
    let(:units) { [root] }

    it 'returns the matched users of the unit and its descendants' do
      expect(result.payload[:user_ids]).to contain_exactly(root_member.id, child_member.id, sibling_member.id)
    end
  end

  context 'with overlapping units' do
    let(:units) { [root, child, other_root] }

    it 'returns each user once' do
      expect(result.payload[:user_ids])
        .to contain_exactly(root_member.id, child_member.id, sibling_member.id, other_member.id)
    end
  end

  context 'when the manager of a unit is not a member' do
    let(:units) { [sibling] }

    it 'does not add the manager' do
      manager = Workforce::Person.find_by(user: root_member)
      Workforce::Unit.find(sibling.id).update!(manager_external_xid: manager.external_xid)

      expect(result.payload[:user_ids]).to contain_exactly(sibling_member.id)
    end
  end

  context 'with a unit without matched members' do
    let(:units) { [create(:workforce_unit, parent: other_root)] }

    it 'returns no users' do
      expect(result).to be_success
      expect(result.payload[:user_ids]).to be_empty
    end
  end

  context 'when the units resolve to more users than the limit' do
    let(:units) { [root] }

    it 'returns an error that names the limit' do
      stub_const("#{described_class}::MAX_USERS", 2)

      expect(result).to be_error
      expect(result.reason).to eq(:too_many_users)
      expect(result.message).to include('more than 2 users')
    end
  end

  describe 'access' do
    let_it_be(:other_tenant) { create(:group_with_plan, plan: :ultimate_plan) }
    let_it_be(:hidden_unit) { create(:workforce_unit, hierarchy: create(:workforce_hierarchy, group: other_tenant)) }

    it 'reports a unit of another tenant and a missing unit identically' do
      missing = Gitlab::GlobalId.build(model_name: 'Workforce::Unit', id: non_existing_record_id)
      hidden = resolve(user, [hidden_unit])
      absent = described_class.new(user, [missing], organization: organization).execute

      expect([hidden.reason, absent.reason]).to all(eq(:not_accessible))
      expect(hidden.message.sub(hidden_unit.to_global_id.to_s, 'X')).to eq(absent.message.sub(missing.to_s, 'X'))
    end

    it 'denies access with the flag disabled' do
      stub_feature_flags(workforce_unit_filter: false)

      expect(result.reason).to eq(:not_accessible)
    end

    it 'denies access to a Developer' do
      developer = create(:user, developer_of: tenant)

      expect(resolve(developer, [child]).reason).to eq(:not_accessible)
    end
  end

  context 'with no units' do
    let(:units) { [] }

    it 'returns no users without querying' do
      expect { expect(result.payload[:user_ids]).to eq([]) }.not_to exceed_all_query_limit(0)
    end
  end

  describe 'organization' do
    let_it_be(:other_organization) { create(:organization) }
    let_it_be(:other_tenant) do
      create(:group_with_plan, plan: :ultimate_plan, organization: other_organization, maintainers: user)
    end

    let_it_be(:other_org_unit) { create(:workforce_unit, hierarchy: create(:workforce_hierarchy, group: other_tenant)) }

    it 'reports a readable unit of another organization as not accessible' do
      expect(resolve(user, [other_org_unit]).reason).to eq(:not_accessible)
    end

    it 'accepts the unit when the organization matches' do
      expect(resolve(user, [other_org_unit], organization: other_organization)).to be_success
    end

    it 'reports every unit as not accessible without an organization' do
      expect(resolve(user, [child], organization: nil).reason).to eq(:not_accessible)
    end

    it 'reports a unit of an instance-level hierarchy as not accessible' do
      instance_unit = create(:workforce_unit, hierarchy: create(:workforce_hierarchy, :instance_level))

      result = resolve(user, [instance_unit], organization: instance_unit.hierarchy.organization)

      expect(result.reason).to eq(:not_accessible)
    end
  end

  describe 'token authorizer' do
    it 'resolves the units when the authorizer allows the tenant group' do
      authorizer = ->(group) { group == tenant }

      result = resolve(user, [child], token_authorizer: authorizer)

      expect(result.payload[:user_ids]).to contain_exactly(child_member.id)
    end

    it 'reports the units as not accessible when the authorizer denies the tenant group' do
      expect(resolve(user, [child], token_authorizer: ->(_group) { false }).reason).to eq(:not_accessible)
    end

    it 'asks once per hierarchy' do
      authorizer = instance_double(Proc)
      allow(authorizer).to receive(:call).and_return(true)

      resolve(user, [root, child, sibling], token_authorizer: authorizer)

      expect(authorizer).to have_received(:call).with(tenant).once
    end
  end
end
