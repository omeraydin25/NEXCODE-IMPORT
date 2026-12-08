# frozen_string_literal: true

module Ci
  module Artifactable
    extend ActiveSupport::Concern

    include ObjectStorable
    include Gitlab::Ci::Artifacts::Logger

    STORE_COLUMN = :file_store
    NotSupportedAdapterError = Class.new(StandardError)

    FILE_FORMAT_ADAPTERS = {
      # While zip is a streamable file format, performing streaming
      # reads requires that each entry in the zip has certain headers
      # present at the front of the entry. These headers are OPTIONAL
      # according to the file format specification. GitLab Runner uses
      # Go's `archive/zip` to create zip archives, which does not include
      # these headers. Go maintainers have expressed that they don't intend
      # to support them: https://github.com/golang/go/issues/23301#issuecomment-363240781
      #
      # If you need GitLab to be able to read Artifactables, store them in
      # raw or gzip format instead of zip.
      gzip: Gitlab::Ci::Build::Artifacts::Adapters::GzipStream,
      raw: Gitlab::Ci::Build::Artifacts::Adapters::RawStream
    }.freeze

    CODEQUALITY_MAX_BYTES = 50.megabytes

    # A gzip file type without an entry is limited to DecompressedArtifactSizeValidator::DEFAULT_MAX_BYTES.
    MAX_DECOMPRESSED_BYTES_BY_FILE_TYPE = {
      'junit' => 100.megabytes
    }.freeze

    included do
      enum :file_format, {
        raw: 1,
        zip: 2,
        gzip: 3
      }, suffix: true

      scope :expired_before, ->(timestamp) { where(arel_table[:expire_at].lt(timestamp)) }
      scope :expired, -> { expired_before(Time.current) }
      scope :project_id_in, ->(ids) { where(project_id: ids) }
    end

    def each_blob(&blk)
      raise NotSupportedAdapterError, 'This file format requires a dedicated adapter' unless file_format_adapter_class

      validate_raw_size!

      if parse_remote_artifact_from_local_copy?
        each_blob_from_local_copy(&blk)
      else
        validate_decompressed_size!
        log_artifacts_filesize(file.model)

        file.open do |stream|
          file_format_adapter_class.new(stream).each_blob(&blk)
        end
      end
    end

    private

    # Downloads the remote file once and reuses the local copy for both
    # decompressed-size validation and parsing.
    def each_blob_from_local_copy(&blk)
      file.use_open_file(unlink_early: false) do |open_file|
        validate_decompressed_size!(local_archive_path: open_file.file_path)
        log_artifacts_filesize(file.model)

        File.open(open_file.file_path, 'rb') do |stream|
          file_format_adapter_class.new(stream).each_blob(&blk)
        end
      end
    end

    def parse_remote_artifact_from_local_copy?
      file.respond_to?(:object_store) &&
        file.object_store == ObjectStorage::Store::REMOTE
    end

    # A raw artifact is read whole into memory, so its stored size is the parsed
    # size. Only Code Quality reports are limited; other raw types are unchanged.
    def validate_raw_size!
      return unless raw_file_format? && defined?(file_type) && file_type == 'codequality'
      return if size.nil? || size <= CODEQUALITY_MAX_BYTES
      return unless codequality_size_limit_enabled?

      raise ::Ci::JobArtifact::FileTooLargeError,
        "#{file_type} artifact of #{size} bytes exceeds the #{CODEQUALITY_MAX_BYTES} bytes limit"
    end

    def validate_decompressed_size!(local_archive_path: nil)
      ::Gitlab::Ci::Artifacts::DecompressedArtifactSizeValidator.new(
        file: file,
        file_format: file_format.to_sym,
        max_bytes: max_size_for_file_type,
        local_archive_path: local_archive_path
      ).validate!
    end

    def file_format_adapter_class
      FILE_FORMAT_ADAPTERS[file_format.to_sym]
    end

    # @return [Integer] the decompressed size limit in bytes
    def max_size_for_file_type
      (defined?(file_type) && MAX_DECOMPRESSED_BYTES_BY_FILE_TYPE[file_type]) ||
        Gitlab::Ci::Artifacts::DecompressedArtifactSizeValidator::DEFAULT_MAX_BYTES
    end

    def codequality_size_limit_enabled?
      Feature.enabled?(:codequality_report_size_limit, Project.actor_from_id(project_id))
    end
  end
end
