# frozen_string_literal: true

require_relative '../lib/tooling/lefthook/gettext_files'

exit Tooling::Lefthook::GettextFiles.new.execute
