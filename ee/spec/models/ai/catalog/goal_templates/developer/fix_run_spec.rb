# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Ai::Catalog::GoalTemplates::Developer::FixRun, feature_category: :duo_agent_platform do
  let(:merge_request) { build_stubbed(:merge_request) }

  describe '.vars' do
    it 'raises for an action that is not a fix run' do
      expect { described_class.vars(resource: merge_request, params: { action: 'approved' }) }
        .to raise_error(Ai::Catalog::GoalTemplates::Base::UnsupportedEventError,
          'Unsupported fix run action: "approved"')
    end
  end
end
