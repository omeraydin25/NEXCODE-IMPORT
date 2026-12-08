# frozen_string_literal: true

module EE
  module Gitlab
    module Encryption
      module DbKeyBaseRotation
        module FileReencryptor
          extend ::Gitlab::Utils::Override

          private

          # @note Immutable replicators keep their checksum on a created event, so verification is reset
          #   first, like {EE::GitlabUploader#recalculate_checksum_for_geo}. Blob replicators have no
          #   updated event; a created event makes secondaries download the file again.
          override :after_rewrite
          def after_rewrite(record)
            super

            reset_primary_verification(record)
            record.geo_create_event!
          end

          def reset_primary_verification(record)
            return unless ::Gitlab::Geo.primary?

            record.verification_pending!
          rescue StandardError => e
            ::Gitlab::ErrorTracking.track_exception(e, table_name: file_table.name, record_id: record.id)
          end
        end
      end
    end
  end
end
