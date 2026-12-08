# frozen_string_literal: true

module Govern
  module PolicyPlatform
    # Maps a policy scope between the editor's hash (govern_policy_scope.json)
    # and the typed `PolicyScope` message. An id entry in the hash is a
    # positive integer or `{ 'id' => integer }`, and a numeric string such as
    # `'42'` stands for that integer, as it does in the store.
    module PolicyScope
      MATCH_MODE_PREFIX = 'MATCH_MODE_'
      CRITERIA = %w[groups business_impact application business_unit exposure].freeze
      PERSONAL = 'personal'
      ARCHIVED = 'archived'
      PROJECT_TYPES = [PERSONAL, ARCHIVED].freeze
      SCOPE_KEYS = %w[match_mode compliance_frameworks projects].concat(CRITERIA).freeze
      CRITERIA_KEYS = %w[including excluding].freeze

      class << self
        # @raise [ValidationError] for a scope or criterion that is not an object or has an
        #   unknown key, entries that are not a list, an entry without a positive integer id, or
        #   an excluded project type other than PROJECT_TYPES
        def to_message(scope)
          return if unset?(scope)

          scope = object(scope, 'policy_scope', SCOPE_KEYS)

          ::Gitlab::PolicyPlatform::V1::PolicyScope.new(
            match_mode: Protobuf.enum(scope['match_mode'], MATCH_MODE_PREFIX),
            compliance_frameworks: ids(scope['compliance_frameworks'], 'compliance_frameworks'),
            projects: project_criteria(scope['projects']),
            **CRITERIA.to_h { |key| [key.to_sym, criteria(scope[key], key)] }
          )
        end

        def from_message(message)
          return unless message

          {
            'match_mode' => Protobuf.wire(message.match_mode, MATCH_MODE_PREFIX),
            'compliance_frameworks' => message.compliance_frameworks.to_a.presence,
            'projects' => project_criteria_hash(message.projects),
            **CRITERIA.index_with { |key| criteria_hash(message[key]) }
          }.compact
        end

        private

        def unset?(value)
          value.nil? || value == {}
        end

        # @note Dropping an entry or a mistyped key would widen or narrow what the policy
        #   applies to, so anything the message cannot carry fails the whole scope.
        def ids(entries, field)
          # The store accepts numeric string ids the same way, so both stores take the same documents.
          ids = list(entries, field).map do |entry|
            id = entry.is_a?(Hash) ? entry['id'] : entry
            ::Govern::PolicyEngine::ScopeCriterion.coerced_id(id) || id
          end
          raise ValidationError, "policy_scope.#{field} ids must be integers" unless ids.all?(Integer)
          # The store's schema refuses them too, and the engine's sweep drops them.
          raise ValidationError, "policy_scope.#{field} ids must be positive" unless ids.all?(&:positive?)

          ids
        end

        def list(entries, field)
          return [] if entries.nil?
          raise ValidationError, "policy_scope.#{field} entries must be a list" unless entries.is_a?(Array)

          entries
        end

        def criteria(criteria, key)
          return if unset?(criteria)

          criteria = object(criteria, "policy_scope.#{key}", CRITERIA_KEYS)

          ::Gitlab::PolicyPlatform::V1::Criteria.new(
            including: ids(criteria['including'], key), excluding: ids(criteria['excluding'], key)
          )
        end

        def project_criteria(criteria)
          return if unset?(criteria)

          criteria = object(criteria, 'policy_scope.projects', CRITERIA_KEYS)
          typed, excluding = list(criteria['excluding'], 'projects')
            .partition { |entry| entry.is_a?(Hash) && entry.key?('type') }
          excluded_types = typed.map { |entry| entry.fetch('type') }
          unknown_types = excluded_types - PROJECT_TYPES

          if unknown_types.any?
            raise ValidationError, "policy_scope.projects cannot exclude #{unknown_types.join(', ')} projects"
          end

          if typed.any? { |entry| entry.key?('id') }
            raise ValidationError, 'policy_scope.projects excludes by type or by id, not both in one entry'
          end

          ::Gitlab::PolicyPlatform::V1::ProjectCriteria.new(
            including: ids(criteria['including'], 'projects'),
            excluding: ids(excluding, 'projects'),
            exclude_personal: excluded_types.include?(PERSONAL),
            exclude_archived: excluded_types.include?(ARCHIVED)
          )
        end

        def object(value, field, keys)
          raise ValidationError, "#{field} must be an object" unless value.is_a?(Hash)

          value = value.deep_stringify_keys
          unknown_keys = value.keys - keys
          raise ValidationError, "#{field} has unknown keys: #{unknown_keys.join(', ')}" if unknown_keys.any?

          value
        end

        def criteria_hash(criteria)
          return unless criteria

          { 'including' => criteria.including.to_a, 'excluding' => criteria.excluding.to_a }
        end

        # @note S03 serializes the exclusion flags as typed entries after the ids.
        def project_criteria_hash(criteria)
          return unless criteria

          excluding = criteria.excluding.to_a
          excluding << { 'type' => PERSONAL } if criteria.exclude_personal
          excluding << { 'type' => ARCHIVED } if criteria.exclude_archived

          { 'including' => criteria.including.to_a, 'excluding' => excluding }
        end
      end
    end
  end
end
