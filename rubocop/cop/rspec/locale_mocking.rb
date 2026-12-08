# frozen_string_literal: true

require 'rubocop-rspec'

module RuboCop
  module Cop
    module RSpec
      # Checks for stubbing the locale in specs. A stub on `I18n.locale` does not
      # change `FastGettext.locale`, so `_()` and the other gettext helpers still
      # use the old locale. `Gitlab::I18n.with_locale` sets both.
      #
      # @example
      #
      #   # bad
      #   allow(I18n).to receive(:locale).and_return('en')
      #   allow(Gitlab::I18n).to receive(:locale).and_return('en')
      #
      #   # good
      #   Gitlab::I18n.with_locale(:en) do
      #     ...
      #   end
      class LocaleMocking < RuboCop::Cop::Base
        MSG = "Don't stub the locale, use `Gitlab::I18n.with_locale` instead."

        RESTRICT_ON_SEND = %i[to].freeze

        # @!method locale_mocking?(node)
        def_node_matcher :locale_mocking?, <<~PATTERN
          (send
            (send nil? :allow (const {nil? cbase (const {nil? cbase} :Gitlab)} :I18n))
            :to
            `(send nil? :receive (sym :locale))
          )
        PATTERN

        def on_send(node)
          add_offense(node) if locale_mocking?(node)
        end
        alias_method :on_csend, :on_send
      end
    end
  end
end
