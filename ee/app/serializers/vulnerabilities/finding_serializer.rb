# frozen_string_literal: true

class Vulnerabilities::FindingSerializer < BaseSerializer
  include WithPagination

  entity Vulnerabilities::FindingEntity

  def represent(resource, opts = {})
    resource = paginator.paginate(resource) if paginated?

    super
  end
end
