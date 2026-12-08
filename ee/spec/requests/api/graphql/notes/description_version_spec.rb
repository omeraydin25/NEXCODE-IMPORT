# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Querying description versions of an issuable', feature_category: :team_planning do
  include GraphqlHelpers

  using RSpec::Parameterized::TableSyntax

  let_it_be(:project) { create(:project, :public) }
  let_it_be(:member) { create(:user, developer_of: project) }
  let_it_be(:issue) { create(:issue, project: project) }
  let_it_be(:merge_request) { create(:merge_request, source_project: project) }

  let(:issuable) { public_send(issuable_type) }
  let(:issuable_key) { issuable.base_class_name.underscore.to_sym }

  let!(:version_1) { create(:description_version, issuable_key => issuable, description: 'AAAA') }
  let!(:version_2) { create(:description_version, issuable_key => issuable, description: 'secret') }
  let!(:version_3) { create(:description_version, issuable_key => issuable, description: 'BBBB') }

  let(:query) do
    graphql_query_for(:project, { full_path: project.full_path },
      query_graphql_field(graphql_field, { iid: issuable.iid.to_s }, <<~FIELDS)
        notes(first: 10) {
          nodes {
            systemNoteMetadata {
              descriptionVersion { id deleted description diff }
            }
          }
        }
      FIELDS
    )
  end

  let(:versions) do
    graphql_dig_at(graphql_data, :project, graphql_field, :notes, :nodes, :system_note_metadata, :description_version)
      .index_by { |version| GitlabSchema.parse_gid(version['id']).model_id.to_i }
  end

  before do
    stub_licensed_features(description_diffs: true)

    [version_2, version_3].each do |version|
      note = create(:note, :system, noteable: issuable, project: project, note: 'changed the description')
      create(:system_note_metadata, note: note, action: 'description', description_version: version)
    end
  end

  where(:issuable_type, :graphql_field, :user_type) do
    :issue         | :issue         | :anonymous
    :issue         | :issue         | :member
    :merge_request | :merge_request | :anonymous
    :merge_request | :merge_request | :member
  end

  with_them do
    let(:current_user) { user_type == :member ? member : nil }

    context 'when the version is deleted' do
      it 'does not return its description or diff', :aggregate_failures do
        version_2.delete!

        post_graphql(query, current_user: current_user)

        expect(versions[version_2.id]).to include('deleted' => true, 'description' => nil, 'diff' => nil)
        expect(versions[version_3.id]['diff']).to include('AAAA').and include('BBBB')
        expect(versions[version_3.id]['diff']).not_to include('secret')
      end
    end

    context 'when the version is not deleted' do
      it 'returns its description and diff', :aggregate_failures do
        post_graphql(query, current_user: current_user)

        expect(versions[version_2.id]).to include('deleted' => false, 'description' => 'secret')
        expect(versions[version_2.id]['diff']).to include('secret')
      end
    end
  end
end
