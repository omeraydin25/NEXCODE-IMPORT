# frozen_string_literal: true

module EE
  module Commits
    module CreateService
      extend ::Gitlab::Utils::Override

      private

      override :validate!
      def validate!
        super

        check_free_user_cap_over_limit! # order matters here, this needs to come before size check for storage limits
        validate_repository_size!
      end

      def check_free_user_cap_over_limit!
        ::Namespaces::FreeUserCap::Enforcement.new(project.root_ancestor)
                                              .git_check_over_limit!(::Commits::CreateService::ValidationError)
      end

      def validate_repository_size!
        raise_error(size_checker.error_message.commit_error) if size_checker.above_size_limit?
      end

      def size_checker
        project.repository_size_checker
      end
    end
  end
end
