# frozen_string_literal: true

require 'open3'
require 'pathname'
require_relative 'file_helper'

module Keeps
  module Helpers
    module RubocopFixer
      class Autocorrector
        def initialize(logger:, batch_size:, skip_file:)
          @file_helper = FileHelper.new
          @logger = logger
          @batch_size = batch_size
          @skip_file = skip_file
        end

        # @note Returns the files fixed by the first batch that fixes any, an empty array when no file in the list
        #   can be fixed and the rule is skipped from now on, or nil when RuboCop fails.
        def fix(rule, todo_file, files)
          fixed = []

          files.each_slice(batch_size) do |batch|
            fixed = fix_batch(rule, todo_file, batch)
            break if fixed.nil? || fixed.any?
          end

          file_helper.skip_cop(skip_file, rule) if fixed == []

          fixed
        end

        def autocorrect(files)
          rubocop('--autocorrect', '--force-exclusion', *files)
        end

        # @note Checks every cop, not only the one being fixed, because autocorrect runs every cop and can add
        #   offenses for others. Their todo exclusions still apply, so only new offenses count.
        def offending_files(files)
          out = rubocop('--format', 'files', '--force-exclusion', *files)
          out.lines.map { |path| Pathname(path.strip).relative_path_from(Pathname.pwd).to_s }
        end

        private

        attr_reader :file_helper, :logger, :batch_size, :skip_file

        # @note RuboCop exits with 1 when offenses remain. Anything else, including being killed, is a failure.
        def rubocop(*args)
          out, err, status = Open3.capture3(ENV.to_h.merge('REVEAL_RUBOCOP_TODO' => nil), 'rubocop', *args)
          return out if status.success? || status.exitstatus == 1

          raise ::Gitlab::Housekeeper::Shell::Error, "Failed with #{status}\nOutput: #{out}\nError: #{err}\n"
        end

        # @note RuboCop skips excluded files, so their exclusions come off before autocorrecting.
        def fix_batch(rule, todo_file, files)
          file_helper.remove_exclusions(todo_file, files)
          autocorrect(files)
          still_offending = offending_files(files)
          fixed = files - still_offending

          if still_offending.any?
            logger.warn "#{still_offending.count} files still have offenses after autocorrecting #{rule}. " \
              "Keeping them excluded"
          end

          ::Gitlab::Housekeeper::Shell.execute('git', 'checkout', todo_file, *still_offending)
          FileUtils.rm(todo_file) if fixed.any? && file_helper.remove_exclusions(todo_file, fixed) == 0

          fixed
        rescue ::Gitlab::Housekeeper::Shell::Error => e
          logger.warn "RuboCop failed for #{rule}, reverting: #{e.message}"
          ::Gitlab::Housekeeper::Shell.execute('git', 'checkout', todo_file, *files)
          nil
        end
      end
    end
  end
end
