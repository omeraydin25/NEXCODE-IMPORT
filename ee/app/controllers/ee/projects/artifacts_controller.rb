# frozen_string_literal: true

module EE
  module Projects
    module ArtifactsController
      extend ::Gitlab::Utils::Override

      private

      override :audit_download
      def audit_download(build, filename)
        super

        ::Ci::ArtifactDownloadAuditor.new(
          current_user: current_user,
          build: build,
          artifact: job_artifact,
          filename: filename
        ).execute
      end

      override :audit_destroy
      def audit_destroy(artifact)
        super

        ::Ci::ArtifactDeletionAuditor.new(artifacts: [artifact], current_user: current_user).execute
      end
    end
  end
end
