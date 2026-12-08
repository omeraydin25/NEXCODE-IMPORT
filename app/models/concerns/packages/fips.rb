# rubocop:disable Naming/FileName -- The file name is kept lowercase while the module is named FIPS
# frozen_string_literal: true

module Packages
  module FIPS
    extend ActiveSupport::Concern

    DisabledError = Class.new(StandardError)
  end
end
# rubocop:enable Naming/FileName
