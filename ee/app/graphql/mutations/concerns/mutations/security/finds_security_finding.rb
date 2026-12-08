# frozen_string_literal: true

module Mutations
  module Security
    module FindsSecurityFinding
      private

      def find_security_finding(uuid, project_path, scope: ::Security::Finding)
        return scope.find_by_uuid(uuid) unless project_path

        project = ::Project.find_by_full_path(project_path)
        return unless project

        scope.by_project_id_and_uuid(project.id, nil, uuid).first
      end
    end
  end
end
