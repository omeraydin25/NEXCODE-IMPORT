# frozen_string_literal: true

module Pajamas
  class ProgressComponent < Pajamas::Component
    VARIANT_OPTIONS = [:default, :info, :primary, :success, :warning, :danger].freeze
    DEFAULT_MAX = 100

    def initialize(value: 0, max: DEFAULT_MAX, variant: :default, aria_label: nil)
      @value = value.to_f
      @max = max.to_f > 0 ? max.to_f : DEFAULT_MAX
      @variant = filter_attribute(variant&.to_sym, VARIANT_OPTIONS, default: :default)
      @variant = :info if @variant == :primary
      @aria_label = aria_label || _('Progress bar')
    end

    private

    def format_number(number)
      (number % 1) == 0 ? number.to_i : number
    end
  end
end
