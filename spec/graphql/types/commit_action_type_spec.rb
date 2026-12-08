# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Types::CommitActionType, feature_category: :source_code_management do
  it 'exposes the correct arguments' do
    expect(described_class.arguments.keys).to match_array(
      %w[action content contentFile encoding executeFilemode filePath lastCommitId previousPath]
    )
  end
end
