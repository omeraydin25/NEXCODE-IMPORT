# frozen_string_literal: true

module RuboCop
  module Cop
    module Danger
      # Checks for methods and constants defined outside a class or module in a Dangerfile.
      #
      # Danger evaluates every Dangerfile in the same `Danger::Dangerfile` context,
      # so these definitions are shared by all Dangerfiles and can collide.
      #
      # @example
      #   # bad
      #   SEE_DOC = 'See the documentation.'
      #
      #   def helper_message
      #     SEE_DOC
      #   end
      #
      #   # good - move the code to a Danger plugin in tooling/danger/
      #   message(my_plugin.helper_message)
      #
      #   # good - wrap the code in a class or module
      #   module Tooling
      #     class MyDangerfile
      #       SEE_DOC = 'See the documentation.'
      #     end
      #   end
      class TopLevelDefinition < RuboCop::Cop::Base
        MSG = 'Methods and constants defined outside a class or module in a Dangerfile are shared ' \
          'by all Dangerfiles and can collide. Move them to a Danger plugin in tooling/danger/, ' \
          'or wrap them in a class or module. ' \
          'See https://gitlab.com/gitlab-org/gitlab/-/issues/454412'

        def on_def(node)
          check(node)
        end
        alias_method :on_defs, :on_def
        alias_method :on_casgn, :on_def

        private

        def check(node)
          return if node.each_ancestor(:class, :module, :sclass).any?

          add_offense(node)
        end
      end
    end
  end
end
