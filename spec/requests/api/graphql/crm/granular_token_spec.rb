# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'CRM contacts and organizations read with a granular token', feature_category: :service_desk do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }
  let_it_be(:group) { create(:group, :private, reporters: user) }
  let_it_be(:project) { create(:project, :private, group: group) }
  let_it_be(:organization) { create(:crm_organization, group: group) }
  let_it_be(:contact) { create(:contact, group: group, organization: organization) }

  let(:boundary_object) { group }
  let(:request) { post_graphql(query, token: { personal_access_token: pat }) }

  def assignable(permission)
    ::Authz::PermissionGroups::Assignable.preferred_for_permission(permission).name
  end

  def granular_pat(boundary, permissions, additional_scopes: [])
    create(:granular_pat, user: user, boundary: ::Authz::Boundary.for(boundary),
      permissions: permissions.map { |permission| assignable(permission) }, additional_scopes: additional_scopes)
  end

  describe 'Group.contacts' do
    let(:query) do
      graphql_query_for(:group, { full_path: group.full_path }, 'contacts { nodes { id organization { id } } }')
    end

    context 'when the granular token authorizes contacts and organizations' do
      let(:pat) { granular_pat(group, [:read_group, :read_crm_contact, :read_crm_organization]) }

      it 'returns the contacts with their organization', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:group, :contacts, :nodes, :id)).to eq([global_id_of(contact).to_s])
        expect(graphql_data_at(:group, :contacts, :nodes, :organization, :id))
          .to eq([global_id_of(organization).to_s])
      end
    end

    context 'when the granular token authorizes contacts only' do
      let(:pat) { granular_pat(group, [:read_group, :read_crm_contact]) }

      it 'returns the contacts without their organization', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:group, :contacts, :nodes, :id)).to eq([global_id_of(contact).to_s])
        expect(graphql_data_at(:group, :contacts, :nodes, :organization)).to eq([nil])
      end
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group contacts] }
    end

    it 'avoids N+1 queries with a granular token' do
      pat = granular_pat(group, [:read_group, :read_crm_contact, :read_crm_organization])
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, token: { personal_access_token: pat }) }

      create(:contact, group: group, organization: create(:crm_organization, group: group))

      expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_query_limit(control)
    end
  end

  describe 'Group.organizations' do
    let(:query) { graphql_query_for(:group, { full_path: group.full_path }, 'organizations { nodes { id } }') }

    context 'when the granular token authorizes organizations' do
      let(:pat) { granular_pat(group, [:read_group, :read_crm_organization]) }

      it 'returns the organizations', :aggregate_failures do
        request

        expect_graphql_errors_to_be_empty
        expect(graphql_data_at(:group, :organizations, :nodes, :id)).to eq([global_id_of(organization).to_s])
      end
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group organizations] }
    end

    it 'avoids N+1 queries with a granular token' do
      pat = granular_pat(group, [:read_group, :read_crm_organization])
      control = ActiveRecord::QueryRecorder.new { post_graphql(query, token: { personal_access_token: pat }) }

      create(:crm_organization, group: group)

      expect { post_graphql(query, token: { personal_access_token: pat }) }.not_to exceed_query_limit(control)
    end
  end

  describe 'Group.contactStateCounts' do
    let(:query) { graphql_query_for(:group, { full_path: group.full_path }, 'contactStateCounts { all }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_crm_contact] do
      let(:skipped_data_path) { %i[group contact_state_counts all] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group contact_state_counts] }
    end
  end

  describe 'Group.organizationStateCounts' do
    let(:query) { graphql_query_for(:group, { full_path: group.full_path }, 'organizationStateCounts { all }') }

    it_behaves_like 'authorizing granular token permissions for GraphQL with a skipped child type',
      [:read_group, :read_crm_organization] do
      let(:skipped_data_path) { %i[group organization_state_counts all] }
    end

    it_behaves_like 'denying a granular token that only authorizes the parent of a field', :read_group do
      let(:parent_data_path) { %i[group] }
      let(:field_data_path) { %i[group organization_state_counts] }
    end
  end

  describe 'contacts of an issue' do
    let_it_be(:issue) { create(:issue, project: project) }

    let(:crm_scope) { { boundary: ::Authz::Boundary.for(group), permissions: [assignable(:read_crm_contact)] } }

    before_all do
      create(:issue_customer_relations_contact, issue: issue, contact: contact)
    end

    shared_examples 'contacts of the issue' do
      context 'when the granular token also authorizes the contacts of the group' do
        let(:pat) { granular_pat(project, [:read_work_item], additional_scopes: [crm_scope]) }

        it 'returns the contacts', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(*contacts_path, :nodes, :id)).to eq([global_id_of(contact).to_s])
        end
      end

      context 'when the granular token only covers the project' do
        let(:pat) { granular_pat(project, [:read_work_item]) }

        it 'does not return the contacts', :aggregate_failures do
          request

          expect_graphql_errors_to_be_empty
          expect(graphql_data_at(parent_field)).to be_present
          expect(graphql_data_at(*contacts_path, :nodes, :id)).to be_blank
        end
      end
    end

    context 'when querying the issue' do
      let(:parent_field) { :issue }
      let(:contacts_path) { %i[issue customer_relations_contacts] }
      let(:query) do
        graphql_query_for(:issue, { id: global_id_of(issue) }, 'customerRelationsContacts { nodes { id } }')
      end

      it_behaves_like 'contacts of the issue'
    end

    context 'when querying the work item widget' do
      let(:parent_field) { :work_item }
      let(:contacts_path) { %i[work_item features crm_contacts contacts] }
      let(:query) do
        graphql_query_for(:work_item, { id: global_id_of(WorkItem.find(issue.id)) },
          'features { crmContacts { contacts { nodes { id } } } }')
      end

      it_behaves_like 'contacts of the issue'
    end
  end
end
