# frozen_string_literal: true

module Gitlab
  module Encryption
    module DbKeyBaseRotation
      # Re-encrypts with the current `db_key_base` key the files of a {FileTable} that an older key
      # encrypted, and stores them again at the same path.
      #
      # A file doesn't record which key encrypted it, so each one is downloaded and decrypted with the
      # current key alone. Only the files that fail are rewritten. The row is locked while its file is
      # written, so a concurrent delete or move to another store can't leave a stray copy behind.
      #
      # A file that no retry would fix is counted as an error: no key decrypts it, it is missing, or its
      # new bytes decrypt differently. Any other error, such as a storage timeout, is raised, so that the
      # background operation retries the job.
      class FileReencryptor
        # Reported in place of the file's error, which can quote its path
        FileError = Class.new(StandardError)
        MissingFileError = Class.new(StandardError)
        RoundTripError = Class.new(StandardError)

        PERMANENT_ERRORS = [Lockbox::DecryptionError, MissingFileError, RoundTripError].freeze

        StoredFile = Struct.new(:bytes, :content_type)

        Counts = TableReencryptor::Counts

        # @param file_table [FileTable] the table whose files to re-encrypt
        # @param dry_run [Boolean] count the files to re-encrypt without writing them
        def initialize(file_table, dry_run: false)
          @file_table = file_table
          @dry_run = dry_run
          @reported_failures = Set.new
        end

        # @param relation [ActiveRecord::Relation] a batch of {FileTable#scope}, for example a background
        #   operation's sub-batch
        # @return [Counts] the outcome of the files, which add up to the rows {FileTable#filter} keeps
        def reencrypt(relation)
          file_table.filter(relation).to_a.sum(Counts.zero) do |record|
            count(reencrypt_record(record))
          end
        end

        private

        attr_reader :file_table, :dry_run, :reported_failures

        def reencrypt_record(record)
          uploader = record.file
          stored = read_stored(uploader)
          return :skipped if decrypts?(uploader.db_key_base_lockbox(current_key_only: true), stored.bytes)

          ciphertext = reencrypted(uploader, stored.bytes)
          return :reencrypted if dry_run

          rewrite(record, ciphertext, stored.content_type)
        rescue *PERMANENT_ERRORS => e
          track_failure(e, record)
          :error
        end

        # @note An object is read without a HEAD, and the read returns nothing only for a 404, so a
        #   storage timeout is raised rather than taken for a missing file.
        # @return [StoredFile] the encrypted bytes, as stored
        def read_stored(uploader)
          raise MissingFileError, 'the file is missing' if uploader.file.nil?

          if uploader.file_storage?
            raise MissingFileError, 'the file is missing' unless uploader.file.exists?

            return StoredFile.new(uploader.file.read, nil)
          end

          remote_file = uploader.fetch_remote_file
          raise MissingFileError, 'the file is missing' unless remote_file

          StoredFile.new(remote_file.body, remote_file.content_type)
        end

        def decrypts?(box, ciphertext)
          box.decrypt(ciphertext)
          true
        rescue Lockbox::DecryptionError
          false
        end

        # @note The new bytes are checked before they replace the only copy.
        # @raise [Lockbox::DecryptionError] when no key decrypts the file
        # @return [String] the file encrypted with the current key
        def reencrypted(uploader, stored)
          plaintext = uploader.db_key_base_lockbox.decrypt(stored)
          current_box = uploader.db_key_base_lockbox(current_key_only: true)
          ciphertext = current_box.encrypt(plaintext)

          raise RoundTripError, 'the re-encrypted file decrypts differently' unless
            ActiveSupport::SecurityUtils.secure_compare(current_box.decrypt(ciphertext), plaintext)

          ciphertext
        end

        # rubocop:disable CodeReuse/ActiveRecord -- generic over the tables with encrypted files
        def rewrite(record, ciphertext, content_type)
          stored = false

          file_table.model.transaction do
            # A row locked elsewhere, for example being deleted, is skipped as a conflict rather than waited on
            locked = file_table.scope.lock('FOR NO KEY UPDATE SKIP LOCKED')
              .find_by(file_table.model.primary_key => record.id)
            next :conflict unless same_file?(locked, record)

            store(record.file, ciphertext, content_type)
            stored = true
            :reencrypted
          end
        ensure
          # Outside the transaction, as a CI record's Geo event is written to another database. Also after a
          # failed commit: the new file is stored, and a retry would skip it.
          after_rewrite(record) if stored
        end
        # rubocop:enable CodeReuse/ActiveRecord

        # @return [Boolean] false when the row is gone, or its file moved to another store or path since
        #   it was read
        def same_file?(locked, record)
          locked.present? &&
            locked.file_store == record.file_store &&
            locked.read_attribute(:file) == record.read_attribute(:file)
        end

        # @note Each store replaces the file in one step, so a reader gets the old or the new bytes,
        #   never a part of them, and a failed write leaves the old file.
        def store(uploader, ciphertext, content_type)
          if uploader.file_storage?
            replace_local_file(uploader.file.path, ciphertext)
          else
            # An object storage PUT replaces the object atomically. The object keeps the content type
            # its GET returned, so no HEAD is needed.
            uploader.file.store(CarrierWave::SanitizedFile.new(CarrierWaveStringFile.new_file(
              file_content: ciphertext,
              filename: File.basename(uploader.file.path),
              content_type: content_type || 'application/octet-stream'
            )))
          end
        end

        def replace_local_file(path, ciphertext)
          temp_path = "#{path}.reencrypt-#{SecureRandom.hex(8)}"
          mode = File.stat(path).mode & 0o7777

          File.open(temp_path, File::WRONLY | File::CREAT | File::EXCL, mode, binmode: true) do |file|
            file.write(ciphertext)
            file.fsync
          end

          File.rename(temp_path, path)
        ensure
          FileUtils.rm_f(temp_path) if temp_path && File.exist?(temp_path)
        end

        # @note Overridden in EE, so that Geo secondaries download the new file.
        def after_rewrite(_record); end

        # @note Only the first failure of each kind is reported, so that files no key decrypts don't
        #   report one error each. The counts include them all.
        def track_failure(exception, record)
          return unless reported_failures.add?(exception.class)

          error = FileError.new("#{file_table.name} couldn't re-encrypt a file (#{exception.class.name})")
          error.set_backtrace(exception.backtrace)

          Gitlab::ErrorTracking.track_exception(error, table_name: file_table.name, record_id: record.id)
        end

        def count(outcome)
          Counts.zero.tap { |counts| counts[outcome] = 1 }
        end
      end
    end
  end
end

Gitlab::Encryption::DbKeyBaseRotation::FileReencryptor.prepend_mod
