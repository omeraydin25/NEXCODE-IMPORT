# frozen_string_literal: true

module Banzai
  class ReferenceResolver
    include Gitlab::Utils::StrongMemoize

    def self.from_context(context)
      new(
        project: context[:project],
        group: context[:group],
        record: context[:record],
        organization: context[:organization]
      )
    end

    def initialize(project: nil, group: nil, record: nil, organization: nil)
      @project = project
      @group = group
      @record = record
      @explicit_organization = organization
    end

    def organization_id
      container_id = (@project || @group)&.organization_id

      if @explicit_organization && container_id && @explicit_organization.id != container_id
        Gitlab::ErrorTracking.track_and_raise_for_dev_exception(
          ArgumentError.new('Explicit organization does not match the content organization'),
          explicit_organization_id: @explicit_organization.id,
          container_organization_id: container_id
        )
      end

      container_id || @explicit_organization&.id || record_organization_id
    end
    strong_memoize_attr :organization_id

    def resolving(&block)
      Gitlab::Organizations::Isolation.allow_query_scoping(&block)
    end

    def projects
      Project.all
    end

    def namespaces
      Namespace.all
    end

    def groups
      Group.all
    end

    def users
      User.all
    end

    def records(model)
      model.all
    end

    def routes_by_paths(paths)
      Route.by_paths(paths)
    end

    def organization_user_details
      return Organizations::OrganizationUserDetail.none unless organization_id

      Organizations::OrganizationUserDetail.for_references.in_organization(organization_id)
    end

    def cache_key
      organization_id
    end

    def request_store_key(name)
      [name, cache_key]
    end

    private

    def record_organization_id
      return unless @record
      return @record.organization_id if @record.has_attribute?(:organization_id)

      @record.organization&.id
    end
  end
end
