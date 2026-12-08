# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'EE organization routes', feature_category: :organization do
  # The key of an etag-cached endpoint is its request path, so a second URL for
  # one resource would give the poller and the code that invalidates it two
  # different keys. See doc/development/polling.md.
  describe 'endpoints polled with etag caching' do
    # Asserted by endpoint rather than with `be_routable`, which the
    # `/*unmatched_route` catch-all satisfies for any string.
    {
      '/-/identity_verification/verification_state' =>
        'users/identity_verification#verification_state',
      '/users/identity_verification/verification_state' =>
        'users/registrations_identity_verification#verification_state'
    }.each do |path, endpoint|
      it "serves #{path} but not its organization-scoped form" do
        expect(get(path)).to route_to(endpoint)
        expect(get("/o/my-org#{path}")).to route_to_route_not_found
      end
    end

    it 'covers every EE etag route that does not address a group or a project' do
      scoped = ::Gitlab::EtagCaching::Router::Rails.ee_routes.reject do |route|
        route.caller_id.start_with?('Projects::', 'Groups::')
      end

      expect(scoped.map(&:name)).to match_array(
        %w[user_identity_verification_state active_user_identity_verification_state]
      )
    end
  end
end
