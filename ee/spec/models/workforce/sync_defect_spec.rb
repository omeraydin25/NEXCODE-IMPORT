# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Workforce::SyncDefect, feature_category: :value_stream_management do
  let_it_be(:hierarchy) { create(:workforce_hierarchy) }
  let_it_be(:other_hierarchy) { create(:workforce_hierarchy) }

  describe 'associations' do
    it { is_expected.to belong_to(:hierarchy).class_name('Workforce::Hierarchy').required }
  end

  describe 'enums' do
    it 'keeps the stored integers of the subject kinds' do
      expect(described_class.subject_kinds).to eq('person' => 0, 'workforce_unit' => 1, 'membership' => 2)
    end

    it 'keeps the stored integers of the reasons' do
      expect(described_class.reasons).to eq(
        'missing_identifier' => 0, 'duplicate_identifier' => 1, 'duplicate_email' => 2, 'missing_name' => 3,
        'value_too_long' => 4, 'parent_not_found' => 5, 'parent_cycle' => 6, 'manager_not_found' => 7,
        'missing_unit' => 8, 'unit_not_found' => 9
      )
    end
  end

  describe 'validations' do
    subject(:defect) { build(:workforce_sync_defect, hierarchy: hierarchy) }

    it { is_expected.to be_valid }
    it { is_expected.to validate_presence_of(:subject_kind) }
    it { is_expected.to validate_presence_of(:reason) }
    it { is_expected.to validate_length_of(:external_xid).is_at_most(255) }
    it { is_expected.to validate_length_of(:related_xid).is_at_most(255) }
    it { is_expected.to validate_numericality_of(:row_number).only_integer.is_greater_than(0).allow_nil }

    it 'accepts a row number as the only locator' do
      defect.assign_attributes(external_xid: nil, row_number: 12)

      expect(defect).to be_valid
    end

    it 'rejects a defect without a locator' do
      defect.assign_attributes(external_xid: nil, row_number: nil)

      expect(defect).not_to be_valid
      expect(defect.errors[:row_number]).to include("can't be blank")
    end
  end

  describe 'database constraints' do
    it 'rejects a defect without a locator' do
      expect do
        described_class.insert_for_hierarchy(hierarchy, [{ subject_kind: :person, reason: :missing_identifier }])
      end.to raise_error(ActiveRecord::StatementInvalid, /check_workforce_hierarchy_sync_defects_locator/)
    end
  end

  it_behaves_like 'a workforce hierarchy scoped model', :workforce_sync_defect

  describe '.delete_for_hierarchy' do
    before do
      stub_const('BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE', 2)
    end

    it 'deletes the defects of the hierarchy in batches, leaving other tenants' do
      create_list(:workforce_sync_defect, 3, hierarchy: hierarchy)
      other_defect = create(:workforce_sync_defect, hierarchy: other_hierarchy)

      queries = ActiveRecord::QueryRecorder.new { described_class.delete_for_hierarchy(hierarchy) }

      expect(queries.log.grep(/\ADELETE/).size).to eq(2)
      expect(described_class.all).to contain_exactly(other_defect)
    end
  end

  describe '.insert_for_hierarchy' do
    let(:defects) do
      [
        { subject_kind: :person, reason: :missing_identifier, row_number: 3 },
        { subject_kind: :workforce_unit, reason: :parent_not_found, external_xid: 'SUP_ORG_2', row_number: 7 },
        { subject_kind: :membership, reason: :unit_not_found, external_xid: '1001', related_xid: 'SUP_ORG_9' }
      ]
    end

    before do
      stub_const('BatchDeleteDependentAssociations::DEPENDENT_ASSOCIATIONS_BATCH_SIZE', 2)
    end

    it 'inserts the defects in batches with the tenant of the hierarchy' do
      queries = ActiveRecord::QueryRecorder.new { described_class.insert_for_hierarchy(hierarchy, defects) }

      expect(queries.log.grep(/\AINSERT/).size).to eq(2)
      expect(described_class.in_hierarchy(hierarchy).order(:id)).to match([
        have_attributes(subject_kind: 'person', reason: 'missing_identifier', row_number: 3, external_xid: nil,
          group_id: hierarchy.group_id),
        have_attributes(subject_kind: 'workforce_unit', reason: 'parent_not_found', external_xid: 'SUP_ORG_2',
          row_number: 7),
        have_attributes(subject_kind: 'membership', reason: 'unit_not_found', external_xid: '1001',
          related_xid: 'SUP_ORG_9', row_number: nil)
      ])
    end

    it 'sets the organization as the tenant of an instance-level hierarchy' do
      instance_hierarchy = create(:workforce_hierarchy, :instance_level)

      described_class.insert_for_hierarchy(instance_hierarchy, defects)

      expect(described_class.in_hierarchy(instance_hierarchy)).to all(
        have_attributes(group_id: nil, organization_id: instance_hierarchy.organization_id)
      )
    end

    it 'accepts objects that convert to a hash' do
      defect = Struct.new(:subject_kind, :reason, :row_number, keyword_init: true)
        .new(subject_kind: :person, reason: :duplicate_email, row_number: 1)

      described_class.insert_for_hierarchy(hierarchy, [defect])

      expect(described_class.in_hierarchy(hierarchy).sole).to be_reason_duplicate_email
    end

    it 'inserts nothing for an empty list' do
      expect { described_class.insert_for_hierarchy(hierarchy, []) }.not_to change { described_class.count }
    end
  end

  describe 'separation from the hierarchy' do
    it 'is not reachable from any hierarchy model, so hierarchy reads never return defects' do
      hierarchy_models = [Workforce::Hierarchy, Workforce::Person]

      targets = hierarchy_models.flat_map(&:reflect_on_all_associations).map(&:klass)

      expect(targets).not_to include(described_class)
    end

    it 'does not turn a defect into a person' do
      create(:workforce_sync_defect, hierarchy: hierarchy, subject_kind: :person)

      expect(Workforce::Person.in_hierarchy(hierarchy)).to be_empty
    end
  end

  describe 'attribute minimisation' do
    it 'stores no email or name' do
      expect(described_class.column_names).to all(exclude('email').and(exclude('name')))
    end
  end
end
