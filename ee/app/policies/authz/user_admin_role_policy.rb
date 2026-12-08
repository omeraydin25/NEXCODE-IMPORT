# frozen_string_literal: true

module Authz
  class UserAdminRolePolicy < BasePolicy
    delegate { :global }
  end
end
