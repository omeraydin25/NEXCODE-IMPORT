# frozen_string_literal: true

module PackageMetadata # rubocop:disable Gitlab/BoundedContexts -- Existing context, registered in https://gitlab.com/gitlab-org/gitlab/-/work_items/642128
  module DataStore
    # Every write transaction on the `gitlab_pm` tables opens here, on the PMDB base model, so moving
    # them to the `pm` database (https://gitlab.com/groups/gitlab-org/-/work_items/24330) changes one place.
    # The malware tables stay on `sec`, with `SecApplicationRecord.transaction`, until that epic's
    # step B4 moves them to `pm` and onto the PMDB base model.
    module Transaction
      # @yield the writes to commit together
      # @return [Object] the block's result
      def pm_transaction(&block)
        ::PackageMetadata::ApplicationRecord.transaction(&block)
      end
    end
  end
end
