# frozen_string_literal: true

module Govern
  module PolicyStore
    # ActiveRecord implementation of the evaluation recorder port from
    # gems/gitlab-policy-store, backing it with the govern_policy_evaluations
    # and govern_policy_violations tables.
    #
    # Not an authorization boundary: permission checks belong to the calling
    # service layer.
    class ActiveRecordEvaluationRecorder < ::Gitlab::PolicyStore::Ports::EvaluationRecorder
      def record(attributes)
        evaluation = build_evaluation(recordable_attributes(attributes))
        validate_record!(evaluation)
        # Read before inserting: once the evaluation has an id, its association would query for them.
        violations = evaluation.violations.to_a

        ::Govern::PolicyEvaluation.transaction do
          insert_evaluation!(evaluation)
          insert_violations!(violations)
        end

        # Postgres truncates the nanosecond timestamps Rails assigned, so a value object
        # built from the in-memory record would never equal one a later read returns.
        to_value_object(::Govern::PolicyEvaluation.find(evaluation.id), violations)
      end

      private

      # The associations are loaded once, so validating each violation costs no query.
      def build_evaluation(attributes)
        organization = ::Organizations::Organization.find_by_id(attributes[:organization_id])
        policy = ::Govern::Policy.find_by_id(attributes[:policy_id])

        evaluation = ::Govern::PolicyEvaluation.new(
          organization: organization,
          policy: policy,
          policy_version: attributes[:policy_version],
          trigger_type: attributes[:trigger_type],
          mode: attributes[:mode],
          verdict: attributes[:verdict],
          evaluated_at: attributes[:evaluated_at],
          project_id: attributes[:project_id],
          environment_id: attributes[:environment_id],
          user_id: attributes[:user_id]
        )

        (attributes[:violations] || []).each do |entry|
          evaluation.violations.build(organization: organization, policy: policy, details: entry['details'])
        end

        evaluation
      end

      # Validating the evaluation validates its built violations too.
      def validate_record!(record)
        return if record.valid?

        messages = record.errors.full_messages +
          record.violations.flat_map { |violation| violation.errors.full_messages }

        raise ::Gitlab::PolicyStore::ValidationError, messages.uniq.to_sentence
      end

      def insert_evaluation!(evaluation)
        row = evaluation.attributes.except('id', 'created_at', 'updated_at')

        evaluation.id = ::Govern::PolicyEvaluation.insert!(row, returning: %w[id]).rows.dig(0, 0)
      end

      def insert_violations!(violations)
        return if violations.empty?

        rows = violations.map do |violation|
          violation.attributes.except('id', 'created_at', 'updated_at')
            .merge('govern_policy_evaluation_id' => violation.evaluation.id)
        end
        ids = ::Govern::PolicyViolation.insert_all!(rows, returning: %w[id]).rows.flatten

        violations.zip(ids) { |violation, id| violation.id = id }
      end

      def to_value_object(record, violations)
        ::Gitlab::PolicyStore::Evaluation.new(
          id: record.id,
          organization_id: record.organization_id,
          policy_id: record.govern_policy_id,
          policy_version: record.policy_version,
          trigger_type: record.trigger_type,
          mode: record.mode,
          verdict: record.verdict,
          evaluated_at: record.evaluated_at,
          project_id: record.project_id,
          environment_id: record.environment_id,
          user_id: record.user_id,
          violations: violations.map do |violation|
            ::Gitlab::PolicyStore::Violation.new(id: violation.id, details: violation.details.deep_dup)
          end
        )
      end
    end
  end
end
