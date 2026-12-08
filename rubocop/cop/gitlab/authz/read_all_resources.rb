# frozen_string_literal: true

module RuboCop
  module Cop
    module Gitlab
      module Authz
        # Flags checks and new grants of the instance-wide `read_all_resources` permission.
        #
        # `read_all_resources` lets admins and auditors read everything. A
        # check of it can't be granted to custom roles or custom admin roles
        # one resource at a time, so check a permission for the data being
        # read instead. Only the base policies may enable it.
        #
        # @example
        #   # bad
        #   user.can_read_all_resources?
        #   Ability.allowed?(user, :read_all_resources)
        #   rule { can?(:read_all_resources) }.enable :read_snippet
        #   rule { maintainer }.enable :read_all_resources
        #   authenticated_with_can_read_all_resources!
        #
        #   # good
        #   Ability.allowed?(user, :read_runner, runner)
        #
        class ReadAllResources < ::RuboCop::Cop::Base
          MSG = 'Avoid checking `read_all_resources`. Check a permission for the data being read instead, ' \
            'granted to admins and auditors so neither loses access. ' \
            'See https://gitlab.com/gitlab-org/gitlab/-/work_items/642566.'

          MSG_GRANT = 'Only the base policies may enable `read_all_resources`. ' \
            'Grant a permission for the data being read instead. ' \
            'See https://gitlab.com/gitlab-org/gitlab/-/work_items/642566.'

          PERMISSION = :read_all_resources
          METHODS = %i[can_read_all_resources? authenticated_with_can_read_all_resources!].freeze
          CHECKS = %i[can? allowed? authorize authorize!].freeze
          GRANT_FILES = %w[app/policies/base_policy.rb ee/app/policies/ee/base_policy.rb].freeze

          def on_send(node)
            if METHODS.include?(node.method_name)
              add_offense(node.loc.selector)
            elsif CHECKS.include?(node.method_name)
              permission_args(node).each { |arg| add_offense(arg) }
            elsif node.method?(:enable) && !grant_file?
              permission_args(node).each { |arg| add_offense(arg, message: MSG_GRANT) }
            end
          end
          alias_method :on_csend, :on_send

          private

          def permission_args(node)
            node.arguments.select { |arg| arg.sym_type? && arg.value == PERMISSION }
          end

          def grant_file?
            path = processed_source.file_path
            GRANT_FILES.any? { |file| path.end_with?(file) }
          end
        end
      end
    end
  end
end
