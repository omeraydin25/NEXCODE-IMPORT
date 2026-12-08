# frozen_string_literal: true

module API
  module Helpers
    module Packages
      module Swift
        module ApiErrorFormatter
          extend ::Gitlab::Utils::Override

          CONTENT_VERSION = '1'
          PROBLEM_CONTENT_TYPE = 'application/problem+json'

          override :render_structured_api_error!
          def render_structured_api_error!(hash, status)
            # Section 3.3: errors rendered through `render_api_error!` are RFC 7807 problem details, not
            # GitLab's usual `message` envelope, because that is what the Swift client parses.
            content_type PROBLEM_CONTENT_TYPE
            header 'Content-Version', CONTENT_VERSION

            super(hash.merge('detail' => hash['message']), status)
          end
        end
      end
    end
  end
end
