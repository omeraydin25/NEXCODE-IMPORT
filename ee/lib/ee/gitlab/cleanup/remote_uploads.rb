# frozen_string_literal: true

module EE
  module Gitlab
    module Cleanup
      module RemoteUploads
        extend ::Gitlab::Utils::Override

        # From Ai::DuoWorkflows::SessionFileUploader#dynamic_segment, followed by the filename stored in `file`.
        SESSION_FILE_PATH_REGEXP = %r{\Aai/duo_workflows/session_file/file/(?<id>\d+)/(?<filename>[^/]+)\z}

        private

        override :find_tracked_paths_without_upload_rows
        def find_tracked_paths_without_upload_rows(file_paths)
          super + find_tracked_session_file_paths(file_paths)
        end

        def find_tracked_session_file_paths(file_paths)
          candidates = file_paths.filter_map do |file_path|
            match = SESSION_FILE_PATH_REGEXP.match(file_path)
            [file_path, match[:id].to_i, match[:filename]] if match
          end
          return [] if candidates.empty?

          rows = ::Ai::DuoWorkflows::SessionFile.id_and_filename_pairs(candidates.map(&:second)).to_set

          candidates.filter_map { |file_path, id, filename| file_path if rows.include?([id, filename]) }
        end
      end
    end
  end
end
