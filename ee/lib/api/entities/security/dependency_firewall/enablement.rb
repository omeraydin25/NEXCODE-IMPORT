# frozen_string_literal: true

module API
  module Entities
    module Security
      module DependencyFirewall
        class Enablement < Grape::Entity
          # `enabled`, not `enforced`: enforcement_type already means warn-versus-enforce for a
          # policy, so reusing that word here would read as policy mode rather than availability.
          expose :enabled, documentation: { type: 'Boolean', example: true }
          expose :unreachable_fallback, if: ->(answer, _) { answer.key?(:unreachable_fallback) },
            documentation: {
              type: 'String', values: ::Security::DependencyFirewall::UnreachableFallback::STRICTNESS, example: 'warn',
              desc: 'What a client does with a package it cannot evaluate because GitLab is unreachable.'
            }
          expose :expires_at, if: ->(answer, _) { answer.key?(:expires_at) },
            documentation: {
              type: 'DateTime', example: '2026-11-13T09:00:00Z',
              desc: 'Until when a client can reuse `unreachable_fallback` while GitLab is unreachable.'
            }
        end
      end
    end
  end
end
