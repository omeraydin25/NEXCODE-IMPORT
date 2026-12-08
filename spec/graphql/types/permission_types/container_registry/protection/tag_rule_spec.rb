# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::PermissionTypes::ContainerRegistry::Protection::TagRule, feature_category: :container_registry do
  include GraphqlHelpers

  it 'exposes the destroy permission field' do
    expect(described_class).to have_graphql_fields(:destroy_container_registry_protection_tag_rule).only
  end

  describe 'destroyContainerRegistryProtectionTagRule' do
    let_it_be(:project) { create(:project) }
    let_it_be(:rule) { create(:container_registry_protection_tag_rule, project: project) }
    let_it_be(:maintainer) { create(:user, maintainer_of: project) }
    let_it_be(:developer) { create(:user, developer_of: project) }

    it 'resolves from delete_container_registry_protection_tag_rule' do
      expect(resolve_field(:destroy_container_registry_protection_tag_rule, rule, current_user: maintainer)).to be(true)
    end

    it 'is false for a user who cannot delete the rule' do
      expect(resolve_field(:destroy_container_registry_protection_tag_rule, rule, current_user: developer)).to be(false)
    end

    it 'is false when delete_container_registry_protection_tag_rule is denied' do
      stub_ability(maintainer, rule, delete_container_registry_protection_tag_rule: false)

      expect(
        resolve_field(:destroy_container_registry_protection_tag_rule, rule, current_user: maintainer)
      ).to be(false)
    end
  end
end
