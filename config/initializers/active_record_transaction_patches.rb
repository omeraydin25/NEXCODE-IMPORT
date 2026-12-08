# frozen_string_literal: true

Gitlab::Database.install_transaction_metrics_patches! if ENV['ACTIVE_RECORD_DISABLE_TRANSACTION_METRICS_PATCHES'].blank?

return unless Gitlab.com? || Gitlab.dev_or_test_env?

Gitlab::Database.install_transaction_context_patches! if ENV['ACTIVE_RECORD_DISABLE_TRANSACTION_CONTEXT_PATCHES'].blank?
