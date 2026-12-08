# frozen_string_literal: true

module Ml
  # Marks the artifact packages of deleted runs or model versions, and their files, for destruction.
  # Each method returns the number of rows it marked. The including class defines BATCH_PAUSE.
  module PackageDestructionMarking
    # Each file update writes every index of packages_package_files, so the statements stay small.
    PACKAGE_FILE_SUB_BATCH_SIZE = 100

    private

    # @note Call it in the transaction that deletes the rows, so a killed job still leaves the packages marked.
    def mark_packages(package_ids)
      return 0 if package_ids.empty?

      ::Packages::Package.id_in(package_ids).not_pending_destruction.update_all(status: :pending_destruction)
    end

    # @note Runs after the packages are marked, so the cleanup of an ml_model package's last file destroys the
    #   package. The packages left without files are destroyed at the end.
    def mark_package_slice(package_ids)
      marked = package_ids.sum { |package_id| mark_package_files(package_id) }

      ::Packages::MlModel::DestroyOrphanedPackagesService.new(package_ids).execute

      marked
    end

    # @note Batches per package and status in id order, so each lookup reads only unmarked entries of the
    #   (package_id, status, id) index. A `status != 1` filter walks every file that is already marked.
    def mark_package_files(package_id)
      ::Packages::PackageFile.statuses.except(:pending_destruction).keys.sum do |status|
        marked = 0

        ::Packages::PackageFile.for_package_ids(package_id).with_status(status)
          .each_batch(of: self.class::PACKAGE_FILE_SUB_BATCH_SIZE) do |files|
          marked += files.update_all(status: :pending_destruction)
          sleep(self.class::BATCH_PAUSE)
        end

        marked
      end
    end
  end
end
