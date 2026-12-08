# frozen_string_literal: true

# Runs one work-item-list query through both the PostgreSQL finder
# (WorkItems::WorkItemsFinder) and the Elasticsearch finder
# (Search::AdvancedFinders::WorkItemsFinder) and reports where they disagree.
#
# Membership and ordering are reported separately (see WorkItemListParityResult)
# because a missing row is a correctness bug while a differently ordered
# identical set is a sort parity issue, per the acceptance criteria in
# https://gitlab.com/gitlab-org/gitlab/-/issues/628644.
module WorkItemsFinderParityHelpers
  WorkItemListParityResult = Struct.new(:postgres_ids, :elasticsearch_ids, keyword_init: true) do
    def membership_match?
      postgres_ids.to_set == elasticsearch_ids.to_set
    end

    def only_in_postgres
      postgres_ids - elasticsearch_ids
    end

    def only_in_elasticsearch
      elasticsearch_ids - postgres_ids
    end

    def ordering_match?
      membership_match? && postgres_ids == elasticsearch_ids
    end
  end

  # Re-indexes and re-checks once on a membership mismatch, so async Elasticsearch index lag
  # (ProcessBookkeepingService queue) is not reported as a genuine divergence.
  def work_item_parity_result(current_user:, resource_parent:, params:)
    postgres_ids = run_postgres_work_items_finder(current_user, resource_parent, params)
    elasticsearch_ids = run_elasticsearch_work_items_finder(current_user, resource_parent, params)

    result = WorkItemListParityResult.new(postgres_ids: postgres_ids, elasticsearch_ids: elasticsearch_ids)
    return result if result.membership_match?

    # Re-index and re-check once before reporting: a write made in the same example
    # can still be in the queue when the first Elasticsearch read runs.
    ensure_elasticsearch_index!
    elasticsearch_ids = run_elasticsearch_work_items_finder(current_user, resource_parent, params)
    WorkItemListParityResult.new(postgres_ids: postgres_ids, elasticsearch_ids: elasticsearch_ids)
  end

  def run_postgres_work_items_finder(current_user, resource_parent, params)
    finder_params = translate_params_for_postgres(resource_parent, params)
    ::WorkItems::WorkItemsFinder.new(current_user, finder_params).execute.map(&:id)
  end

  # Mirrors Resolvers::Namespaces::WorkItemsResolver#finder: `include_archived` maps to `non_archived`
  # at group scope and is dropped at project scope (see GROUP_NAMESPACE_ONLY_ARGS).
  def translate_params_for_postgres(resource_parent, params)
    translated = params.dup

    if resource_parent.is_a?(Group)
      translated[:non_archived] = !translated.delete(:include_archived) if translated.key?(:include_archived)
    else
      translated.delete(:include_archived)
    end

    translated.merge(parent_key(resource_parent) => resource_parent)
  end

  def run_elasticsearch_work_items_finder(current_user, resource_parent, params)
    context = graphql_context_allowing_elasticsearch
    finder = ::Search::AdvancedFinders::WorkItemsFinder.new(current_user, context, resource_parent, params)
    finder.parent_param = resource_parent

    raise "expected the ES finder to be selected; use_elasticsearch_finder? was false" unless
      finder.use_elasticsearch_finder?

    finder.execute.to_a.map(&:id)
  end

  # `use_elasticsearch_finder?` reads the GraphQL request's operationName off
  # `context[:request]`, so a dummy request naming one of the allowed operations
  # is enough to pass the request-source gate without a real GraphQL query.
  def graphql_context_allowing_elasticsearch
    dummy_request = instance_double(ActionDispatch::Request, params: { 'operationName' => 'getWorkItemsFullEE' })
    context = instance_double(GraphQL::Query::Context)
    allow(context).to receive(:[]).with(:request).and_return(dummy_request)
    context
  end

  def parent_key(resource_parent)
    resource_parent.is_a?(Project) ? :project_id : :group_id
  end
end
