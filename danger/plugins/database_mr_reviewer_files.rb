# frozen_string_literal: true

require_relative '../../tooling/danger/database_mr_reviewer_files'

module Danger
  class DatabaseMrReviewerFiles < ::Danger::Plugin
    include Tooling::Danger::DatabaseMrReviewerFiles
  end
end
