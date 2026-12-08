# frozen_string_literal: true

module API
  module Entities
    class IssuableTimeStats < Grape::Entity
      format_with(:time_tracking_formatter) do |time_spent|
        Gitlab::TimeTrackingFormatter.output(time_spent)
      end

      expose :time_estimate,
        documentation: { type: 'Integer', example: 12600, desc: 'Estimated time to complete, in seconds.' }
      expose :total_time_spent, documentation: { type: 'Integer', example: 3600, desc: 'Total time spent, in seconds.' }
      expose :human_time_estimate,
        documentation: { type: 'String', example: '3h 30m', desc: 'Human-readable `time_estimate`, like `3h 30m`.' }

      with_options(format_with: :time_tracking_formatter) do
        expose :total_time_spent, as: :human_total_time_spent,
          documentation: { type: 'String', example: '1h', desc: 'Human-readable `total_time_spent`, like `3h 30m`.' }
      end

      def total_time_spent
        # Avoids an N+1 query since timelogs are preloaded
        object.timelogs.sum(&:time_spent)
      end
    end
  end
end
