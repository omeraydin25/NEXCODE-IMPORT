# frozen_string_literal: true

# @param factory [Symbol] the factory of the including model
# @param attributes [Proc] the factory attributes that place a record in the given hierarchy
RSpec.shared_examples 'a workforce hierarchy scoped model' do
  |factory, attributes: ->(hierarchy) { { hierarchy: hierarchy } }|
  let_it_be(:group_hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:instance_hierarchy) { create(:workforce_hierarchy, :instance_level) }

  def attributes_in(hierarchy, attributes)
    instance_exec(hierarchy, &attributes)
  end

  it { is_expected.to belong_to(:group).optional }
  it { is_expected.to belong_to(:organization).class_name('Organizations::Organization').optional }

  describe 'sharding key' do
    it 'takes the group of a group-level hierarchy' do
      record = build(factory, **attributes_in(group_hierarchy, attributes))
      record.validate

      expect(record).to have_attributes(group_id: group_hierarchy.group_id, organization_id: nil)
    end

    it 'takes the organization of an instance-level hierarchy' do
      record = build(factory, **attributes_in(instance_hierarchy, attributes))
      record.validate

      expect(record).to have_attributes(group_id: nil, organization_id: instance_hierarchy.organization_id)
    end
  end

  describe 'validations' do
    it 'rejects a record with both a group and an organization' do
      record = build(factory, **attributes_in(group_hierarchy, attributes),
        organization: instance_hierarchy.organization)

      expect(record).not_to be_valid
      expect(record.errors[:base]).to include('Exactly one of group_id, organization_id must be present')
    end

    it 'rejects a subgroup as the tenant' do
      record = build(factory, **attributes_in(group_hierarchy, attributes),
        group: create(:group, parent: create(:group)))

      expect(record).not_to be_valid
      expect(record.errors[:group]).to include('must be a top level Group')
    end
  end

  describe '.in_hierarchy' do
    it 'returns only the records of the hierarchy' do
      record = create(factory, **attributes_in(group_hierarchy, attributes))
      create(factory, **attributes_in(instance_hierarchy, attributes))

      expect(described_class.in_hierarchy(group_hierarchy)).to contain_exactly(record)
    end
  end
end
