# frozen_string_literal: true

module Ci
  class SubscribeBridgeService < ::BaseService
    include ::Gitlab::Utils::StrongMemoize

    def execute(bridge)
      return unless bridge.upstream_project_path

      @bridge = bridge

      unless upstream_project && upstream_project.organization_id == bridge.project.organization_id
        return bridge.drop!(:upstream_bridge_project_not_found)
      end

      return bridge.skip! unless upstream_pipeline

      unless can?(current_user, :read_pipeline, upstream_pipeline)
        return bridge.drop!(:insufficient_upstream_permissions)
      end

      bridge.update!(
        upstream_pipeline: upstream_pipeline,
        upstream_pipeline_partition_id: upstream_pipeline.partition_id)
      bridge.inherit_status_from_upstream!
    end

    private

    def upstream_project
      strong_memoize(:upstream_project) do
        @bridge.upstream_project
      end
    end

    def upstream_pipeline
      strong_memoize(:upstream_pipeline) do
        upstream_project.latest_pipeline(upstream_project.default_branch)
      end
    end
  end
end
