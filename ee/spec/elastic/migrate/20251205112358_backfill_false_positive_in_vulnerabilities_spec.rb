# frozen_string_literal: true

require 'spec_helper'
require File.expand_path('ee/elastic/migrate/20251205112358_backfill_false_positive_in_vulnerabilities.rb')

RSpec.describe BackfillFalsePositiveInVulnerabilities, feature_category: :global_search do
  it_behaves_like 'a deprecated Advanced Search migration', 20251205112358
end
