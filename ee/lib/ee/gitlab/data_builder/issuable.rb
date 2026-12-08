# frozen_string_literal: true

module EE
  module Gitlab
    module DataBuilder
      module Issuable
        extend ::Gitlab::Utils::Override

        private

        override :issue_object_kind_base_types
        def issue_object_kind_base_types
          super + %w[test_case]
        end
      end
    end
  end
end
