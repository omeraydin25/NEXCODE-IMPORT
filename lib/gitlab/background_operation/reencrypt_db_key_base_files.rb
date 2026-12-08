# frozen_string_literal: true

module Gitlab
  module BackgroundOperation
    # {ReencryptDbKeyBase} for the files of a {Gitlab::Encryption::DbKeyBaseRotation::FileTable}: Terraform
    # state versions and `pipeline_variables` pipeline artifacts. The re-encrypted files are the affected
    # rows of `operation_name`, and the other outcomes are kept the same way as for rows.
    #
    # New files are encrypted with the current key, and none is rewritten with an older one: Terraform
    # state versions don't change once written, and replacing a pipeline artifact creates a new row. So
    # once the operation has walked the table, no file is left on an older key, except the ones it
    # reported.
    class ReencryptDbKeyBaseFiles < ReencryptDbKeyBase
      private

      def build_reencryptor
        Gitlab::Encryption::DbKeyBaseRotation::FileReencryptor.new(table)
      end

      def table
        @table ||= begin
          file_table = Gitlab::Encryption::DbKeyBaseRotation::FileTable.find(batch_table.to_s)
          raise ArgumentError, "#{batch_table} has no file encrypted with db_key_base" unless file_table

          file_table.tap { |table| check_table!(table) }
        end
      end

      # @note The sub-batch is read through a model without the uploader, so the files are loaded by
      #   the sub-batch's primary key range.
      # @return [ActiveRecord::Relation]
      def cursor_range(sub_batch, key_columns)
        ids = sub_batch.pluck(key_columns.first) # rubocop:disable CodeReuse/ActiveRecord -- generic over the tables with encrypted files
        return table.scope.none if ids.empty?

        table.scope.where(key_columns.first => ids.first..ids.last) # rubocop:disable CodeReuse/ActiveRecord -- generic over the tables with encrypted files
      end
    end
  end
end
