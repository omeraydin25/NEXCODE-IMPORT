# frozen_string_literal: true

module Ai
  module FlowTriggers
    module FixLoop
      # Stops the fix loop when a fix run ends without a push. Only a push starts the next review, so without one
      # the loop cannot continue. A fix run for a failed pipeline that finishes without a push found no failure to
      # fix, for example a flaky job. The approval still applies, so the merge request is ready.
      class FixRunEndedService
        def initialize(fix_run)
          @fix_run = fix_run
        end

        def execute
          result = FixRunEndedCheck.new(fix_run).execute
          return result if result.error?

          reason = if result.payload[:pipeline_fix_run] && fix_run.status_name == :finished
                     :pipeline_nothing_to_fix
                   else
                     :fix_run_without_push
                   end

          StopService.new(fix_run.merge_request, service_account: result.payload[:trigger].service_account,
            reason: reason, details: { fix_run: fix_run }).execute
        end

        private

        attr_reader :fix_run
      end
    end
  end
end
