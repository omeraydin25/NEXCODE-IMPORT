# frozen_string_literal: true

module Banzai
  module ReferenceParser
    class MentionedUserParser < BaseParser
      self.reference_type = :user

      def references_relation
        reference_resolver.users
      end

      def nodes_visible_to_user(user, nodes)
        mentioned_users = lazy { grouped_objects_for_nodes(nodes, references_relation, self.class.data_attribute) }

        super.select { |node| !node.has_attribute?(self.class.data_attribute) || mentioned_users[node].present? }
      end

      # any user can be mentioned by username
      def can_read_reference?(user, ref_attr, node)
        true
      end
    end
  end
end
