# frozen_string_literal: true

require 'spec_helper'

RSpec.describe GitlabSchema.types['ContainerRepositoryTagPermissions'], feature_category: :container_registry do
  include GraphqlHelpers

  it 'has the expected fields' do
    expected_permissions = [:destroy_container_repository_tag]

    expect(described_class).to have_graphql_fields(expected_permissions).only
  end

  describe 'destroyContainerRepositoryTag' do
    let_it_be(:project) { create(:project) }
    let_it_be(:repository) { create(:container_repository, project: project) }
    let_it_be(:developer) { create(:user, developer_of: project) }
    let_it_be(:reporter) { create(:user, reporter_of: project) }

    let(:tag) { ContainerRegistry::Tag.new(repository, 'tag') }

    it 'resolves from delete_container_repository_tag' do
      expect(resolve_field(:destroy_container_repository_tag, tag, current_user: developer)).to be(true)
    end

    it 'is false when delete_container_repository_tag is not granted' do
      expect(resolve_field(:destroy_container_repository_tag, tag, current_user: reporter)).to be(false)
    end
  end
end
