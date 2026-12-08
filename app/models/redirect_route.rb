# frozen_string_literal: true

class RedirectRoute < ApplicationRecord
  include CaseSensitivity
  include Cells::Claimable
  include Gitlab::Utils::StrongMemoize

  cells_claims_attribute :path, type: CLAIMS_CLAIM_TYPE::CLAIM_TYPE_REDIRECT_ROUTE

  cells_claims_metadata subject_type: CLAIMS_SUBJECT_TYPE::NAMESPACE,
    # We don't just use :namespace_id here, because it's updated by
    # the trigger trigger_sync_redirect_routes_namespace_id, and
    # we have to load it again from the database to get the value.
    # See https://gitlab.com/gitlab-org/gitlab/-/issues/583759
    subject_key: -> { cells_claims_namespace_and_organization_ids&.first },
    organization_key: -> { cells_claims_namespace_and_organization_ids&.last }

  belongs_to :source, polymorphic: true # rubocop:disable Cop/PolymorphicAssociations

  validates :source, presence: true

  validates :path,
    length: { within: 1..255 },
    presence: true,
    uniqueness: { case_sensitive: false }

  scope :for_source_type, ->(source_type) { where(source_type: source_type) }
  scope :by_paths, ->(paths) { where(path: [paths]) }
  scope :matching_path_and_descendants, ->(path) do
    wheres = 'LOWER(redirect_routes.path) = LOWER(?) OR LOWER(redirect_routes.path) LIKE LOWER(?)'

    where(wheres, path, "#{sanitize_sql_like(path)}/%")
  end

  private

  # @note One query serves both subject_key and organization_key. There is no Namespace
  #   association to preload, so this keeps it to one query per record instead of two.
  #   The namespaces JOIN is only needed while organization_key runs.
  def cells_claims_namespace_and_organization_ids
    relation = self.class.where(id: id)
    return [relation.pick(:namespace_id), nil] unless self.class.cells_claims_organization_id_enabled?

    relation
      .joins("LEFT JOIN namespaces ON namespaces.id = redirect_routes.namespace_id")
      .pick(:'redirect_routes.namespace_id', :'namespaces.organization_id')
  end
  strong_memoize_attr :cells_claims_namespace_and_organization_ids
end
