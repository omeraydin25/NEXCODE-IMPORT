# frozen_string_literal: true

class TrialFirstStepsChecklistExperiment < ApplicationExperiment
  def self.context_keys
    %i[namespace]
  end

  control { nil }
  candidate { nil }
end
