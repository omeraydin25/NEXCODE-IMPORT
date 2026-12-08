# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Namespaces::Groups::UnarchiveDescendantsService, feature_category: :groups_and_projects do
  subject(:service) { described_class.new(group) }

  describe 'unarchiving descendant groups' do
    let_it_be_with_reload(:parent_group) { create(:group) }
    let_it_be_with_reload(:group) { create(:group, parent: parent_group) }
    let_it_be_with_reload(:subgroup) { create(:group, parent: group) }
    let_it_be_with_reload(:sub_subgroup) { create(:group, :archived, parent: subgroup) }

    before do
      subgroup.namespace_settings.update!(archived: true)
      group.namespace_settings.update!(archived: true)
    end

    it 'does not unarchive the group itself' do
      service.execute

      expect(group.namespace_settings.reload.archived).to be(true)
    end

    it 'unarchives all descendant groups', :aggregate_failures do
      service.execute

      expect(subgroup.namespace_settings.reload.archived).to be(false)
      expect(sub_subgroup.namespace_settings.reload.archived).to be(false)
    end

    it 'resets the state to ancestor_inherited for archived descendants', :aggregate_failures do
      service.execute

      expect(subgroup.reload.state).to eq('ancestor_inherited')
      expect(sub_subgroup.reload.state).to eq('ancestor_inherited')
    end

    it 'does not unarchive parent groups' do
      parent_group.namespace_settings.update!(archived: true)

      service.execute

      expect(parent_group.namespace_settings.reload.archived).to be(true)
    end

    it 'does not affect groups that are not archived' do
      unarchived_group = create(:group, parent: group)

      expect { service.execute }.not_to change {
        unarchived_group.namespace_settings.reload.archived
      }
    end

    it 'does not change state for non-archived descendants' do
      unarchived_group = create(:group, parent: group)

      expect { service.execute }.not_to change { unarchived_group.reload.state }
    end
  end

  describe 'unarchiving projects' do
    let_it_be_with_reload(:group) { create(:group) }
    let_it_be_with_reload(:archived_project_1) { create(:project, :archived, group: group) }
    let_it_be_with_reload(:archived_project_2) { create(:project, :archived, group: group) }
    let_it_be_with_reload(:non_archived_project) { create(:project, group: group) }

    let_it_be_with_reload(:subgroup) { create(:group, parent: group) }
    let_it_be_with_reload(:subgroup_archived_project) { create(:project, :archived, group: subgroup) }
    let_it_be_with_reload(:subgroup_non_archived_project) { create(:project, group: subgroup) }

    it 'unarchives all archived projects in the group', :aggregate_failures do
      service.execute

      expect(archived_project_1.reload.archived).to be(false)
      expect(archived_project_2.reload.archived).to be(false)
      expect(subgroup_archived_project.reload.archived).to be(false)
    end

    it 'resets the project namespace state to ancestor_inherited', :aggregate_failures do
      service.execute

      expect(archived_project_1.reload.project_namespace.state).to eq('ancestor_inherited')
      expect(archived_project_2.reload.project_namespace.state).to eq('ancestor_inherited')
      expect(subgroup_archived_project.reload.project_namespace.state).to eq('ancestor_inherited')
    end

    it 'does not affect projects that are not archived' do
      expect { service.execute }
        .to not_change { non_archived_project.reload.archived }
          .and not_change { subgroup_non_archived_project.reload.archived }
    end

    it 'does not change state for non-archived project namespaces' do
      expect { service.execute }
        .to not_change { non_archived_project.reload.project_namespace.state }
          .and not_change { subgroup_non_archived_project.reload.project_namespace.state }
    end
  end
end
