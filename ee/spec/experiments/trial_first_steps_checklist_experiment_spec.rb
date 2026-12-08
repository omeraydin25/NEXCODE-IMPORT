# frozen_string_literal: true

require 'spec_helper'

RSpec.describe TrialFirstStepsChecklistExperiment, :experiment, feature_category: :activation do
  it_behaves_like 'defines control and candidate variants'

  it 'declares namespace as its context key' do
    expect(described_class.context_keys).to eq(%i[namespace])
  end
end
