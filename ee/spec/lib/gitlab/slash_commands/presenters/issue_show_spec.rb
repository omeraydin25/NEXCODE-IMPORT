# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::SlashCommands::Presenters::IssueShow, feature_category: :team_planning do
  let(:project) { create(:project) }
  let(:attachment) { subject[:attachments].first }

  subject { described_class.new(issue).present }

  context 'with an issue that has a weight' do
    let(:issue) { create(:issue, project: project, weight: 3) }
    let(:weight_attachment) { attachment[:fields].find { |a| a[:title] == "Weight" } }

    it 'shows the weight' do
      expect(weight_attachment).not_to be_nil
      expect(weight_attachment[:value]).to be(3)
    end
  end
end
