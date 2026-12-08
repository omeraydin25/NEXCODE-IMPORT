# frozen_string_literal: true

module Authz
  class OauthConsentGrantGranularScope < ApplicationRecord
    belongs_to :organization, class_name: 'Organizations::Organization', optional: false
    belongs_to :oauth_consent_grant, optional: false
    belongs_to :granular_scope, optional: false, autosave: true

    populate_sharding_key :organization_id, source: :oauth_consent_grant

    scope :for_grants_outside_group, ->(grants, group) do
      joins(granular_scope: :namespace)
        .where(oauth_consent_grant_id: grants.select(:id))
        .where.not('? = ANY(namespaces.traversal_ids)', group.id)
    end
  end
end
