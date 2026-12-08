# frozen_string_literal: true

# Shared rate-limit check for repository read endpoints. Authenticated requests
# are limited per user; unauthenticated requests are limited per IP and per root
# namespace. All limits default to 0 (disabled), so this is inert until an
# operator sets one.
#
# Staged rules gated by enforce_repository_read_rate_limit; while it is off they
# only log. Each key has its own counter, so in log mode the namespace key also
# counts requests the IP check would have stopped.
#
module CheckRepositoryReadRateLimit
  extend ActiveSupport::Concern

  private

  def check_repository_read_rate_limit!(project)
    if current_user
      check_rate_limit!(:repository_read, scope: { user: current_user })
    else
      check_rate_limit!(:repository_read_unauthenticated, scope: { ip: request.ip })
      return if performed?

      check_rate_limit!(:repository_read_unauthenticated_namespace, scope: { namespace: project.root_ancestor })
    end
  end
end
