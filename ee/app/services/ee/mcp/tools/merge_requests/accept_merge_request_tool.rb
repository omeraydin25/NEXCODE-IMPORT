# frozen_string_literal: true

module EE
  module Mcp
    module Tools
      module MergeRequests
        module AcceptMergeRequestTool
          extend ::Gitlab::Utils::Override

          private

          override :merge_failed_hint
          def merge_failed_hint
            return super unless merge_request.project.merge_trains_enabled?

            if params[:strategy] != 'merge_train' && merge_train_available?
              "Retry with strategy 'merge_train' to add the merge request to the merge train."
            else
              'Use get_merge_request with include: ["pipelines"] to check the merge status and the pipeline ' \
                'for the current head. Run a head pipeline if one is missing, or wait for it to finish ' \
                'if it is running.'
            end
          end

          def merge_train_available?
            ::AutoMerge::MergeTrainService.new(merge_request.project, current_user).available_for?(merge_request)
          end
        end
      end
    end
  end
end
