# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::Widgets::DecisionLog, feature_category: :team_planning do
  describe '.quick_action_commands' do
    it 'supports the decision command' do
      expect(described_class.quick_action_commands).to contain_exactly(:decision)
    end
  end
end
