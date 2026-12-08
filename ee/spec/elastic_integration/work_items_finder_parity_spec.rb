# frozen_string_literal: true

require 'spec_helper'

# Checks WorkItems::WorkItemsFinder (PostgreSQL) and Search::AdvancedFinders::WorkItemsFinder (Elasticsearch)
# agree, per https://gitlab.com/gitlab-org/gitlab/-/issues/628644. Visibility dimensions use project scope to
# avoid the group-hierarchy divergence tracked in https://gitlab.com/gitlab-org/gitlab/-/issues/628643.
RSpec.describe 'Work item list PostgreSQL/Elasticsearch parity', :elastic_delete_by_query,
  :sidekiq_inline, feature_category: :global_search do
  include WorkItemsFinderParityHelpers

  let_it_be(:group) { create(:group) }
  let_it_be(:project) { create(:project, :public, group: group) }
  let_it_be(:current_user) { create(:user) }

  before_all do
    group.add_owner(current_user)
  end

  before do
    stub_ee_application_setting(elasticsearch_search: true, elasticsearch_indexing: true)
  end

  def index_and_wait!(*items)
    Elastic::ProcessBookkeepingService.track!(*items)
    ensure_elasticsearch_index!
  end

  context 'with a plain, unfiltered project-scoped list' do
    let_it_be(:item1) { create(:work_item, project: project, title: 'alpha') }
    let_it_be(:item2) { create(:work_item, project: project, title: 'beta') }

    before do
      index_and_wait!(item1, item2)
    end

    it 'returns the same id set from both finders', :aggregate_failures do
      result = work_item_parity_result(current_user: current_user, resource_parent: project, params: {})

      expect(result).to be_membership_match
      expect(result).to be_ordering_match
      expect(result.only_in_postgres).to be_empty
      expect(result.only_in_elasticsearch).to be_empty
    end
  end

  context 'with confidential work items' do
    let_it_be(:author) { create(:user) }
    let_it_be(:confidential_item) do
      create(:work_item, project: project, confidential: true, author: author)
    end

    let_it_be(:public_item) { create(:work_item, project: project) }

    before do
      index_and_wait!(confidential_item, public_item)
    end

    context 'for a user who cannot see confidential issues' do
      let_it_be(:outsider) { create(:user) }

      before_all do
        project.add_guest(outsider)
      end

      it 'agrees that the confidential item is hidden', :aggregate_failures do
        result = work_item_parity_result(current_user: outsider, resource_parent: project, params: {})

        expect(result).to be_membership_match
        expect(result.postgres_ids).to contain_exactly(public_item.id)
      end
    end

    context 'for the confidential item author' do
      it 'agrees the author can see it', :aggregate_failures do
        result = work_item_parity_result(current_user: author, resource_parent: project, params: {})

        expect(result).to be_membership_match
        expect(result.postgres_ids).to contain_exactly(confidential_item.id, public_item.id)
      end
    end
  end

  context 'with a banned author' do
    let_it_be_with_reload(:author) { create(:user) }
    let_it_be(:item) { create(:work_item, project: project, author: author) }

    before do
      index_and_wait!(item)
      author.ban!
      ensure_elasticsearch_index!
    end

    after do
      author.unban! if author.banned?
    end

    it 'agrees the item is hidden once the author is banned (regression check for !256540)', :aggregate_failures do
      result = work_item_parity_result(current_user: current_user, resource_parent: project, params: {})

      expect(result).to be_membership_match
      expect(result.postgres_ids).to be_empty
    end
  end

  context 'when a member holds a custom role granting read_code but not read_issue' do
    let_it_be(:custom_role) { create(:member_role, :guest, :read_code, namespace: group) }
    let_it_be(:role_member) { create(:user) }
    let_it_be(:role_item) { create(:work_item, project: project) }

    before do
      create(:group_member, :guest, member_role: custom_role, user: role_member, source: group)
      index_and_wait!(role_item)
    end

    it 'returns the same ids from both finders for a member whose custom role grants only read_code',
      :aggregate_failures do
      result = work_item_parity_result(current_user: role_member, resource_parent: project, params: {})

      expect(result).to be_membership_match
      expect(result.postgres_ids).to contain_exactly(role_item.id)
    end
  end

  context 'with archived projects, queried at group scope with include_descendants' do
    let_it_be(:archived_project) { create(:project, :public, :archived, group: group) }
    let_it_be(:archived_item) { create(:work_item, project: archived_project) }
    let_it_be(:active_item) { create(:work_item, project: project) }

    before do
      index_and_wait!(archived_item, active_item)
    end

    context 'when include_archived is false' do
      it 'agrees archived-project items are excluded', :aggregate_failures do
        result = work_item_parity_result(
          current_user: current_user, resource_parent: group,
          params: { include_descendants: true, include_archived: false }
        )

        expect(result).to be_membership_match
        expect(result.postgres_ids).to contain_exactly(active_item.id)
      end
    end

    context 'when include_archived is true' do
      it 'agrees archived-project items are included', :aggregate_failures do
        result = work_item_parity_result(
          current_user: current_user, resource_parent: group,
          params: { include_descendants: true, include_archived: true }
        )

        expect(result).to be_membership_match
        expect(result.postgres_ids).to contain_exactly(archived_item.id, active_item.id)
      end
    end
  end

  # ES's CONTROL_KEYS strip the group-hierarchy flags before they reach Elasticsearch,
  # so only include_descendants (not include_ancestors/exclude_*) is exercised here;
  # left pending at https://gitlab.com/gitlab-org/gitlab/-/issues/628643.
  context 'with the include_descendants hierarchy flag', :aggregate_failures do
    let_it_be(:subgroup) { create(:group, parent: group) }
    let_it_be(:subgroup_project) { create(:project, :public, group: subgroup) }
    let_it_be(:subgroup_item) { create(:work_item, project: subgroup_project) }

    before do
      index_and_wait!(subgroup_item)
    end

    it 'agrees a subgroup item is out of scope from the subgroup itself without include_descendants',
      pending: 'known ES/Postgres divergence, tracked at https://gitlab.com/gitlab-org/gitlab/-/issues/628643' do
      result = work_item_parity_result(
        current_user: current_user, resource_parent: subgroup, params: {}
      )

      expect(result).to be_membership_match
      expect(result.postgres_ids).to be_empty
      expect(result.elasticsearch_ids).to be_empty
    end
  end
end
