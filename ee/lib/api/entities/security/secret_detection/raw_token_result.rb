# frozen_string_literal: true

module API
  module Entities
    module Security
      module SecretDetection
        class RawTokenResult < Grape::Entity
          expose :id, documentation: { type: 'String', example: '1' }
          expose :token_type, documentation: { type: 'String', example: 'gitlab_personal_access_token' }
          expose :status, expose_nil: false,
            documentation: { type: 'String', example: 'active', values: %w[active inactive unknown],
                             desc: 'For GitLab tokens, unknown means no such token was found on this instance. ' \
                               'For partner tokens, unknown means the vendor gave no clear answer.' }
          expose :error, expose_nil: false,
            documentation: {
              type: 'String', example: 'partner_call_cap_reached',
              values: %w[unsupported_token_type excluded_token_type partner_call_cap_reached rate_limited
                verification_failed],
              desc: 'Present instead of status when the token could not be checked. ' \
                'excluded_token_type: the vendor is not called from GitLab. ' \
                'partner_call_cap_reached: the request used its vendor calls or time; resend the token. ' \
                'rate_limited: retry after retry_after seconds. ' \
                'verification_failed: the vendor could not be reached.'
            }
          expose :retry_after, expose_nil: false,
            documentation: {
              type: 'Integer', example: 60, desc: 'Seconds to wait before resending a rate_limited token'
            }
        end
      end
    end
  end
end
