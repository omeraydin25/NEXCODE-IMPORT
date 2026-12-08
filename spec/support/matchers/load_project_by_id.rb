# frozen_string_literal: true

# Matches an ActiveRecord::QueryRecorder whose log loads a project by its primary key, through a preload or
# through the lookup function of UseSqlFunctionForPrimaryKeyLookups.
#
#   expect(recorder).not_to load_project_by_id
RSpec::Matchers.define :load_project_by_id do
  match do |recorder|
    @queries = recorder.log.grep(/FROM (?:"projects" WHERE "projects"\."id" = |find_projects_by_id)/)
    @queries.any?
  end

  failure_message_when_negated do
    "expected no query to load a project by id, but got:\n#{@queries.join("\n")}"
  end
end
