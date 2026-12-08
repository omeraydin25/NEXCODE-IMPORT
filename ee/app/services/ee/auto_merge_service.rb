# frozen_string_literal: true

module EE
  module AutoMergeService
    extend ActiveSupport::Concern
    extend ::Gitlab::Utils::Override

    STRATEGY_MERGE_TRAIN = 'merge_train'

    # The auto-merge strategies that route a merge request through a merge train.
    MERGE_TRAIN_STRATEGIES = [
      STRATEGY_MERGE_TRAIN,
      ::AutoMergeService::STRATEGY_ADD_TO_MERGE_TRAIN_WHEN_CHECKS_PASS
    ].freeze

    EE_STRATEGIES = MERGE_TRAIN_STRATEGIES

    EE_STRATEGY_TO_CLASS_MAP = {
      STRATEGY_MERGE_TRAIN => AutoMerge::MergeTrainService,
      ::AutoMergeService::STRATEGY_ADD_TO_MERGE_TRAIN_WHEN_CHECKS_PASS =>
        AutoMerge::AddToMergeTrainWhenChecksPassService
    }.freeze

    class_methods do
      extend ::Gitlab::Utils::Override
      include ::Gitlab::Utils::StrongMemoize

      override :all_strategies_ordered_by_preference
      def all_strategies_ordered_by_preference
        strong_memoize(:all_strategies_ordered_by_preference) do
          EE_STRATEGIES + super
        end
      end

      private

      def strategy_to_class_map
        super.merge(EE_STRATEGY_TO_CLASS_MAP)
      end
    end

    # @note A car with auto-merge off is stranded, and the merge train strategy returns early for it.
    #   The refresh removes the car, so the next request can succeed.
    override :execute
    def execute(merge_request, strategy = nil)
      return super unless merge_request.on_train? && !merge_request.auto_merge_enabled?

      merge_request.merge_train_car.train.refresh_async

      :failed
    end

    private

    # @note A car stays on its train whatever strategy is requested, so a repeat only updates the merge params.
    override :repeated_set?
    def repeated_set?(merge_request, strategy)
      return super unless merge_request.on_train?

      super(merge_request, merge_request.auto_merge_strategy)
    end

    # @note Only the merge train strategy refreshes the train and removes the car, whatever strategy is stored.
    override :perform_method
    def perform_method(merge_request)
      return super unless merge_request.on_train?

      yield(auto_merge_service_instance(merge_request, STRATEGY_MERGE_TRAIN))
    end
  end
end
