# frozen_string_literal: true

module EE
  module Mutations
    module Ci
      module JobArtifact
        module Destroy
          extend ::Gitlab::Utils::Override

          private

          override :audit_destroy
          def audit_destroy(artifact)
            super

            ::Ci::ArtifactDeletionAuditor.new(artifacts: [artifact], current_user: current_user).execute
          end
        end
      end
    end
  end
end
