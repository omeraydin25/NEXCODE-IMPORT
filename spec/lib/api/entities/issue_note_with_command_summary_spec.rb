# frozen_string_literal: true

require 'spec_helper'

RSpec.describe API::Entities::IssueNoteWithCommandSummary, feature_category: :team_planning do
  it 'omits the summary when the note has no quick action status' do
    note = build_stubbed(:note, noteable: build_stubbed(:issue))

    expect(described_class.represent(note, only: [:summary]).serializable_hash).not_to have_key(:summary)
  end
end
