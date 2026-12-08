# frozen_string_literal: true

module ProjectAuthorizations
  class AuthorizationsRemovedEvent < ::Gitlab::EventStore::Event
    def schema
      {
        'type' => 'object',
        'required' => %w[user_ids],
        'anyOf' => [{ 'required' => %w[project_id] }, { 'required' => %w[project_ids] }],
        'properties' => {
          'project_id' => { 'type' => 'integer' },
          'project_ids' => { 'type' => 'array' },
          'user_ids' => { 'type' => 'array' }
        }
      }
    end
  end
end
