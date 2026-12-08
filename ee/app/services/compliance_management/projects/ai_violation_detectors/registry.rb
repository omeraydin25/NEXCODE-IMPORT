# frozen_string_literal: true

module ComplianceManagement
  module Projects
    module AiViolationDetectors
      # Maps a compliance control name to the detector that raises its violations from AI audit events.
      module Registry
        DETECTORS = {
          'delete_tools_require_approval' => DeleteToolsRequireApprovalDetector
        }.freeze

        class << self
          def detector_for(control_name)
            DETECTORS[control_name.to_s]
          end

          def detectors_for(control_names)
            Array(control_names).filter_map { |name| detector_for(name) }
          end

          def details_keys
            DETECTORS.values.flat_map(&:details_keys).uniq
          end
        end
      end
    end
  end
end
