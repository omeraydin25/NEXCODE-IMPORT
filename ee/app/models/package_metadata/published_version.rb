# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- PackageMetadata is not a registered bounded context; sibling PM models predate the rule; move tracked in https://gitlab.com/gitlab-org/gitlab/-/work_items/638428
  class PublishedVersion < ApplicationRecord
    include BulkInsertSafe

    self.primary_key = :id

    enum :purl_type, ::Enums::Sbom.purl_types

    validates :purl_type, presence: true
    validates :name, presence: true, length: { maximum: 512 }
    validates :version, presence: true, length: { maximum: 512 }

    # One index seek per pair through LATERAL, like AffectedPackage.for_occurrences: an OR chain's
    # planning time grows with the batch. The purl type is a literal so the planner prunes to its
    # partition, and OFFSET 0 stops it flattening the subquery into a join.
    scope :by_purl_type_and_name_versions, ->(purl_type, names_and_versions) do
      purl_type_id = purl_types.fetch(purl_type.to_s)
      next none if names_and_versions.empty?

      pairs = Arel::Nodes::As.new(
        Hashie::Mash.new(name: Arel.sql('pairs(name, version)')),
        Arel::Nodes::Grouping.new(Arel::Nodes::ValuesList.new(names_and_versions.uniq))
      )
      table = quoted_table_name
      lateral = "pairs, LATERAL (SELECT * FROM #{table} " \
        "WHERE #{table}.purl_type = #{connection.quote(purl_type_id)} " \
        "AND #{table}.name = pairs.name AND #{table}.version = pairs.version OFFSET 0) #{table}"

      with(pairs).from(lateral)
    end
  end
end
