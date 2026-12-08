# frozen_string_literal: true

class AddDecompressedSizeToPCiJobArtifactReports < Gitlab::Database::Migration[2.4]
  milestone '19.7'

  def change
    add_column :p_ci_job_artifact_reports, :decompressed_size, :bigint
  end
end
