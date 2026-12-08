# frozen_string_literal: true

module RuboCop
  module Cop
    module Performance
      # Flags `gon.<name> = value` for performance. The setter goes through
      # `Gon.method_missing`, which builds the array of `Gon`'s public methods
      # (about 200 entries) on every assignment. `gon.set_variable` stores the
      # same String key directly. In `Gitlab::GonHelper#add_gon_variables` this
      # saved about 1.5 ms of CPU and 1,200 objects per HTML page (local numbers).
      #
      # @example
      #
      #   # bad
      #   gon.api_version = 'v4'
      #
      #   # good
      #   gon.set_variable('api_version', 'v4')
      #   gon.push(api_version: 'v4', revision: Gitlab.revision)
      #
      class GonAssignment < RuboCop::Cop::Base
        extend RuboCop::Cop::AutoCorrector

        MSG = "For performance, use `gon.set_variable('%<name>s', value)` or `gon.push` instead of " \
          "`gon.%<name>s =`, which allocates in `Gon.method_missing` on every call."

        # @!method gon_assignment(node)
        def_node_matcher :gon_assignment, <<~PATTERN
          (call $(send nil? :gon) _ $_)
        PATTERN

        def on_send(node)
          return unless node.setter_method?
          return if node.method?(:[]=)

          gon_assignment(node) do |receiver, value|
            name = node.method_name.to_s.delete_suffix('=')

            add_offense(node, message: format(MSG, name: name)) do |corrector|
              call = "#{receiver.source}#{node.loc.dot.source}set_variable"
              corrector.replace(node, "#{call}('#{name}', #{value.source})")
            end
          end
        end
        alias_method :on_csend, :on_send
      end
    end
  end
end
