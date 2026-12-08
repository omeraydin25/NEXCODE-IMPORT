# frozen_string_literal: true

module API
  module Entities
    class IssuableReferences < Grape::Entity
      expose :short,
        documentation: {
          type: 'String', example: "&6",
          desc: 'Shortest possible reference, like `!123` for a merge request. When fetched from its own ' \
            'project or group, identical to `relative`.'
        } do |issuable, _options|
        issuable.to_reference
      end

      expose :relative,
        documentation: {
          type: 'String', example: "&6",
          desc: 'Reference relative to the requested project or group, like `!123` in the same project or ' \
            '`other-project!123` in another project of the same group.'
        } do |issuable, options|
        issuable.to_reference(options[:group] || options[:project])
      end

      expose :full,
        documentation: {
          type: 'String', example: "test&6",
          desc: 'Complete reference, including the full project or group path, like `gitlab-org/gitlab!123`. ' \
            'When requested across groups or projects, identical to `relative`.'
        } do |issuable|
        issuable.to_reference(full: true)
      end
    end
  end
end
