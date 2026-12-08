# frozen_string_literal: true

module SecretsManagement
  class ProvisionGroupSecretsManagerWorker
    include ApplicationWorker

    data_consistency :sticky

    urgency :low

    worker_has_external_dependencies!

    defer_on_database_health_signal :gitlab_main_org, [:group_secrets_managers], 1.minute

    idempotent!

    feature_category :secrets_management

    # @note No-op until the class is deleted in https://gitlab.com/gitlab-org/gitlab/-/work_items/604891
    def perform(_current_user_id, _group_secrets_manager_id); end
  end
end
