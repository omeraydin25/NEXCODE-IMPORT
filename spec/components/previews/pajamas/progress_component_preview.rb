# frozen_string_literal: true

module Pajamas
  class ProgressComponentPreview < ViewComponent::Preview
    # Progress
    # ---
    #
    # See its design reference [here](https://design.gitlab.com/components/progress-bar).
    #
    # @param value number
    # @param max number
    # @param variant select {{ Pajamas::ProgressComponent::VARIANT_OPTIONS }}
    # @param aria_label text
    def default(value: 50, max: 100, variant: :default, aria_label: "Storage used")
      render Pajamas::ProgressComponent.new(value: value, max: max, variant: variant, aria_label: aria_label)
    end
  end
end
