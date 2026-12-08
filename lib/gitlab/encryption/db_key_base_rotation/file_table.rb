# frozen_string_literal: true

module Gitlab
  module Encryption
    module DbKeyBaseRotation
      # A table whose rows point to files that Lockbox encrypts with a key derived from `db_key_base`
      # (see {Gitlab::Encryption::DbKeyBaseLockboxKeys}). The row re-encryption doesn't cover them.
      class FileTable
        DEFINITIONS = {
          'terraform_state_versions' => {
            model: 'Terraform::StateVersion',
            conditions: { is_encrypted: true },
            # The uploader's path and key read the state's UUID and project
            preload: :terraform_state
          },
          'ci_pipeline_artifacts' => {
            model: 'Ci::PipelineArtifact',
            conditions: { file_type: :pipeline_variables },
            preload: []
          }
        }.freeze

        # @return [Array<FileTable>] the tables, in the order to re-encrypt them
        def self.tables
          DEFINITIONS.keys.map { |name| find(name) }
        end

        # @param name [String] the table name
        # @return [FileTable, nil]
        def self.find(name)
          definition = DEFINITIONS[name]
          return unless definition

          new(name, definition[:model].constantize, definition[:conditions], definition[:preload])
        end

        attr_reader :name, :model

        # @param name [String] the table name
        # @param model [Class] the model whose uploader is mounted as `file`
        # @param conditions [Hash] the rows whose file is encrypted
        # @param preload [Symbol, Array] the associations the uploader reads
        def initialize(name, model, conditions, preload)
          @name = name
          @model = model
          @conditions = conditions
          @preload = preload
        end

        # @return [Array<String>] the primary key, the cursor of the background operation
        def key_columns
          [model.primary_key]
        end

        # @return [ActiveRecord::Relation] every row, ignoring default scopes
        def scope
          model.unscoped
        end

        # @note The batch is a range of the primary key, so the condition needs no index.
        # @param relation [ActiveRecord::Relation] a batch of {#scope}
        # @return [ActiveRecord::Relation] the batch's rows with an encrypted file
        def filter(relation)
          relation.where(conditions).preload(preload) # rubocop:disable CodeReuse/ActiveRecord -- generic over the tables with encrypted files
        end

        private

        attr_reader :conditions, :preload
      end
    end
  end
end
