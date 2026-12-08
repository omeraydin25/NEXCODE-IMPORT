# frozen_string_literal: true

require_relative '../lib/tooling/lefthook/changed_files'

exit Tooling::Lefthook::ChangedFiles.new(ARGV).execute
