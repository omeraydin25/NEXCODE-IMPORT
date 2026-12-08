# frozen_string_literal: true

module RunnerTokenExpirationInterval
  extend ActiveSupport::Concern

  def effective_runner_token_expiration_interval
    [
      enforced_runner_token_expiration_interval,
      runner_token_expiration_interval&.seconds
    ].compact.min
  end
end
