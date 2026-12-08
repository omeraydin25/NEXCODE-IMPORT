# frozen_string_literal: true

module API
  module Entities
    module Orbit
      class ContextEntity < Grape::Entity
        expose :token, documentation: { type: 'String', example: 'MergeRequest[123]', desc: 'Token as sent.' }
        expose :resolved_token, expose_nil: false,
          documentation: {
            type: 'String',
            example: 'MergeRequest[123]',
            desc: 'Token in `Type[id]` form, or `path@ref` for a branch or commit. Present only when `found` is `true`.'
          }
        expose :type,
          documentation: {
            type: 'String',
            example: 'MergeRequest',
            desc: 'Type of the entity. Possible values: `MergeRequest`, `WorkItem`, `Job`, `Pipeline`, `Branch`, or ' \
              '`Commit`. `null` when `found` is `false`.'
          }
        expose :id,
          documentation: {
            type: 'String',
            example: '123',
            desc: 'Global database ID, in the same form as the node IDs in the graph result, or the branch name or ' \
              'commit SHA. For `iid` and `path@ref` forms, `null` when `found` is `false`. For `Type[id]` and GID ' \
              'tokens, the ID that was sent.'
          }
        expose :found,
          documentation: {
            type: 'Boolean',
            desc: 'If `true`, the entity exists and the user can read it.'
          }
        expose :summary, expose_nil: false,
          documentation: {
            type: 'Hash',
            desc: 'Summary of a found entity. Contains `namespace_path` and `project_path`. `project_path` is `null` ' \
              'for group work items. Other fields can be added.'
          }
        expose :error, expose_nil: false,
          documentation: {
            type: 'Hash',
            desc: 'Error with a `code`: `invalid_token`, `unsupported_type`, or `not_found`. Present when `found` is ' \
              '`false`.'
          }
        expose :expansion,
          documentation: {
            type: 'Hash',
            desc: '`null` when `expand` is `false` or the token was not found. Otherwise, `result` or `error` with a ' \
              '`code`, plus `query`: the named query that ran or would have run, with `name` and `parameters` ' \
              '(`node_ids` and `limit`). `query` is absent for `expansion_unsupported_type`.'
          }
      end
    end
  end
end
