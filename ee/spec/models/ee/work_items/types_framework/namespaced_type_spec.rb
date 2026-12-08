# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::TypesFramework::NamespacedType, feature_category: :team_planning do
  describe '#class' do
    it 'returns the wrapped type class for custom types' do
      custom_type = build(:work_item_custom_type)
      namespaced = described_class.new(custom_type)

      expect(namespaced.class).to eq(WorkItems::TypesFramework::Custom::Type)
    end
  end

  describe '#can_user_create_items?' do
    let_it_be(:group) { create(:group) }
    let_it_be(:project) { create(:project, group: group) }
    let_it_be(:other_project) { create(:project) }
    let_it_be(:test_case_type) { build(:work_item_system_defined_type, :test_case) }
    let_it_be(:issue_type) { build(:work_item_system_defined_type, :issue) }

    def namespaced(type, namespace: project.project_namespace, enabled: true)
      described_class.new(type, enabled: enabled, namespace: namespace)
    end

    context 'when the work_item_test_case_migration feature flag is enabled for the root ancestor' do
      before do
        stub_feature_flags(work_item_test_case_migration: group)
      end

      it 'returns true for test cases' do
        expect(namespaced(test_case_type).can_user_create_items?).to be(true)
      end

      it 'returns false for test cases in another root namespace' do
        expect(namespaced(test_case_type, namespace: other_project.project_namespace).can_user_create_items?)
          .to be(false)
      end

      it 'returns false for test cases when the type is disabled' do
        expect(namespaced(test_case_type, enabled: false).can_user_create_items?).to be(false)
      end
    end

    context 'when the work_item_test_case_migration feature flag is disabled' do
      before do
        stub_feature_flags(work_item_test_case_migration: false)
      end

      it 'returns false for test cases' do
        expect(namespaced(test_case_type).can_user_create_items?).to be(false)
      end

      it 'does not change other types' do
        expect(namespaced(issue_type).can_user_create_items?).to be(true)
      end
    end
  end

  describe '#enabled_by_default_for_new_namespaces?', :request_store do
    let_it_be(:root_group) { create(:group) }
    let_it_be(:issue_type) { build(:work_item_system_defined_type, :issue) }
    let_it_be(:task_type) { build(:work_item_system_defined_type, :task) }

    subject(:namespaced_type) do
      described_class.new(issue_type, namespace: root_group)
    end

    before do
      stub_saas_features(namespace_scoped_work_item_types: true)
    end

    context 'when no settings record exists' do
      it 'returns true' do
        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be true
      end
    end

    context 'when customizable_type_visibility is false' do
      before do
        create(:work_item_settings, namespace: root_group, customizable_type_visibility: false)
      end

      it 'returns true' do
        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be true
      end
    end

    context 'when customizable_type_visibility is true' do
      let_it_be(:settings) do
        create(:work_item_settings, namespace: root_group, customizable_type_visibility: true)
      end

      it 'returns true when no defaults row exists for this type' do
        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be true
      end

      it 'returns false when defaults row has enabled: false' do
        create(:work_item_type_visibility_default, namespace: root_group,
          work_item_type_id: issue_type.id, enabled: false)

        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be false
      end

      it 'returns true when defaults row has enabled: true' do
        create(:work_item_type_visibility_default, namespace: root_group,
          work_item_type_id: issue_type.id, enabled: true)

        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be true
      end
    end

    context 'when namespace is nil' do
      subject(:namespaced_type) do
        described_class.new(issue_type, namespace: nil)
      end

      it 'returns true' do
        expect(namespaced_type.enabled_by_default_for_new_namespaces?).to be true
      end
    end
  end
end
