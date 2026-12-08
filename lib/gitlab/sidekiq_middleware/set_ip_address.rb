# frozen_string_literal: true

module Gitlab
  module SidekiqMiddleware
    class SetIpAddress
      JOB_KEY = 'ip_address_state'

      def call(_worker_class, job, _queue)
        return yield unless job.key?(JOB_KEY)

        ::Gitlab::IpAddressState.with(job[JOB_KEY]) do # rubocop: disable CodeReuse/ActiveRecord -- Non-AR
          yield
        end
      end
    end
  end
end
