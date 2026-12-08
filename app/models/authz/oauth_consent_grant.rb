# frozen_string_literal: true

module Authz
  class OauthConsentGrant < ApplicationRecord
    include EachBatch

    belongs_to :organization, class_name: 'Organizations::Organization', optional: false
    belongs_to :user, optional: false
    belongs_to :application, class_name: 'Authn::OauthApplication', optional: false

    has_many :oauth_consent_grant_granular_scopes, autosave: true
    has_many :granular_scopes, through: :oauth_consent_grant_granular_scopes

    populate_sharding_key :organization_id, source: :user

    enum :status, { authorized: 0, revoked: 1 }
    enum :source, { doorkeeper: 0, iam_consent: 1, trusted_auto_grant: 2, duo_session: 3 }

    validates :status, :source, presence: true

    scope :for_user_and_application, ->(user_id, application_id) do
      where(user_id: user_id, application_id: application_id)
    end
    scope :for_application, ->(application_id) { where(application_id: application_id) }
    scope :active, -> { authorized.not_duo_session }
    scope :id_greater_than, ->(id) { where(arel_table[:id].gt(id)) }
    scope :lock_for_update, -> { lock }
    scope :preload_granular_scopes, -> { preload(:granular_scopes) }

    def self.active_for_user_and_application(user_id, application_id)
      active.for_user_and_application(user_id, application_id).first
    end
  end
end
