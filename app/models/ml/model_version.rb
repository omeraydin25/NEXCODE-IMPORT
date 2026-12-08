# frozen_string_literal: true

module Ml
  class ModelVersion < ApplicationRecord
    include Presentable
    include Sortable
    include SemanticVersionable
    include CacheMarkdownField

    validates :project, :model, presence: true

    validates :version,
      format: Gitlab::Regex.semver_regex,
      uniqueness: { scope: [:project, :model_id] },
      presence: true,
      length: { maximum: 255 }

    validates :description,
      length: { maximum: 10_000 }

    validate :valid_model?, :valid_package?

    belongs_to :model, class_name: 'Ml::Model'
    belongs_to :project
    belongs_to :package, class_name: 'Packages::MlModel::Package', optional: true
    has_one :candidate, class_name: 'Ml::Candidate'
    has_many :metadata, class_name: 'Ml::ModelVersionMetadata'

    delegate :name, to: :model

    scope :order_by_model_id_id_desc, -> { order('model_id, id DESC') }
    scope :latest_by_model, -> {
                              order(model_id: :desc, semver_major: :desc, semver_minor: :desc, semver_patch: :desc)
                                .select('DISTINCT ON (model_id) *')
                            }
    scope :by_version, ->(version) { where("version LIKE ?", "#{sanitize_sql_like(version)}%") }
    scope :for_model, ->(model) { where(project: model.project, model: model) }
    scope :by_project, ->(project) { where(project_id: project.id) }
    scope :including_relations, -> { includes(:project, :model, :candidate) }
    scope :order_by_version, ->(order) { reorder(version: order) }
    scope :lock_for_update, -> { lock('FOR UPDATE') }
    scope :of_deleted_model, -> { joins(:model).where.not(model: { deleted_on: nil }) }
    scope :of_not_deleted_model, -> { joins(:model).where(model: { deleted_on: nil }) }

    cache_markdown_field :description

    def add_metadata(metadata_key_value)
      return unless metadata_key_value.present?

      records = metadata_key_value.map do |entry|
        Ml::ModelVersionMetadata.new(model_version: self, project: project, name: entry[:key], value: entry[:value])
      end

      Ml::ModelVersionMetadata.bulk_create!(records, existing: metadata)
    end

    class << self
      def by_project_id_and_id(project_id, id)
        of_not_deleted_model.find_by(project_id: project_id, id: id)
      end

      def by_project_id_name_and_version(project_id, name, version)
        joins(:model).find_by(model: { name: name, project_id: project_id, deleted_on: nil }, project_id: project_id,
          version: version)
      end

      # @note Call it in a transaction: the row locks last until it ends.
      def lock_ids_and_package_ids(batch_size)
        reorder(:id).lock_for_update.limit(batch_size).pluck(:id, :package_id)
      end
    end

    def version=(value)
      self.semver = value
      super
    end

    private

    def valid_model?
      return unless model

      errors.add(:model, 'model project must be the same') unless model.project_id == project_id
    end

    def valid_package?
      return unless package

      errors.add(:package, 'package must be ml_model') unless package.ml_model?
      errors.add(:package, 'package name must be the same') unless package.name == name
      errors.add(:package, 'package version must be the same') unless package.version == version
      errors.add(:package, 'package project must be the same') unless package.project_id == project_id
    end
  end
end
