# frozen_string_literal: true

module Govern
  module PolicyEngine
    # The settings writer behind the set_setting action. It writes the
    # expected value through ProjectSettingWriter and then re-reads the stored
    # value, because a write can report success without the value sticking.
    #
    # The target is the value the evaluated policy declares for the setting.
    # A policy that declares no value, such as one stored before declarations
    # existed, writes nothing until it is saved again.
    #
    # One decision can report several drifted settings. The worst outcome
    # becomes the aggregate, so one unresolved setting marks the whole
    # enforcement failed.
    #
    # The write runs as the actor and no further: the scheduled and creation
    # callers are expected to pass the system actor, and an actor the write
    # guards refuse leaves the enforcement failed until the next run.
    class ConvergeProjectSettingExecutor
      # The executor loads its own project row. A row shared with the caller can
      # hold unsaved attributes from an earlier failed write, and those would
      # fail this write too. ** absorbs dispatch keywords this executor never reads.
      def initialize(subject:, decision:, actor:, policy:, params: {}, **)
        @project_id = subject.id
        @decision = decision
        @actor = actor
        @policy = policy
        @params = params
      end

      def execute
        return ConvergeOutcome.aggregate([outcome(:converge_rejected, nil, 'project no longer exists')]) unless project

        drifts = SettingDrift.from_decision(decision)

        outcomes =
          if drifts.empty?
            [outcome(:converge_rejected, nil, 'violation names no project setting to write')]
          else
            drifts.map { |drift| converge(drift) }
          end

        ConvergeOutcome.aggregate(outcomes)
      end

      private

      attr_reader :decision, :actor, :policy, :params

      # The processor names the settings two enforce policies disagree on.
      def conflicted_settings
        Array(params[:conflicted_settings])
      end

      # Deleted between the evaluation and this dispatch is a reportable
      # outcome, not a fault that aborts the remaining decisions.
      def project
        @project ||= Project.find_by_id(@project_id)
      end

      def writer
        @writer ||= ProjectSettingWriter.new(project: project, actor: actor, policy: policy)
      end

      def converge(drift)
        setting = drift.setting

        # Two enforce policies demand different values for this setting. A
        # write here would swap the value back and forth on every evaluation,
        # so this reports the conflict instead.
        if conflicted_settings.include?(setting)
          return outcome(:converge_conflict, setting, 'conflicting enforce policies demand different values')
        end

        expected = declared_values[setting]
        if expected.nil?
          return outcome(:converge_rejected, setting,
            "policy declares no expected value for #{setting}; save the policy again to declare it")
        end

        current = stored_value(setting)
        return outcome(:converge_noop, setting, "#{setting} already matches the expected value") if current == expected

        if drift.changed_since_evaluation?(current)
          return outcome(:converge_stale, setting, "#{setting} changed after evaluation (stale drift)")
        end

        write(setting, expected)
      end

      def declared_values
        @declared_values ||= SettingDrift.from_declared(policy.violation_details)
          .to_h { |declared| [declared.setting, declared.expected] }
      end

      def write(setting, expected)
        result = writer.write(setting, expected)
        return outcome(:converge_rejected, setting, result[:message].to_s) if result[:status] != :success

        project.reset

        if stored_value(setting) == expected
          outcome(:converged, setting, "#{setting} converged")
        else
          outcome(:converge_ineffective, setting,
            "#{setting} written but the stored value still disagrees (dropped or coerced on the way in)")
        end
      end

      # The project's own stored value, which is what the evaluation compared
      # against. Never the value a group or instance setting resolves to.
      def stored_value(setting)
        ProjectSettingsContext.settings_for(project)[setting]
      end

      def outcome(kind, setting, note)
        ConvergeOutcome.new(kind, setting, note)
      end
    end
  end
end
