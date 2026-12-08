# frozen_string_literal: true

module Observability
  module SetupActions
    extend ActiveSupport::Concern
    include Gitlab::InternalEventsTracking

    # rubocop:disable Gitlab/ModuleWithInstanceVariables -- view layer requires @namespace, @setup_setting, @covering_group, @setup_details_visible, @has_pipelines_since_setup, @export_variable
    def show
      @namespace = observability_namespace

      track_internal_event(
        'visit_observability_setup_page',
        user: current_user,
        namespace: @namespace,
        additional_properties: { label: observability_context_label }
      )

      @setup_setting = observability_setting

      if @setup_setting
        @covering_group = @setup_setting.group unless @setup_setting.group_id == @namespace.id
        @setup_details_visible = setup_details_visible?(@covering_group)
        return unless @setup_details_visible

        begin
          @has_pipelines_since_setup =
            ::Observability::PipelinesSinceSetupExist
              .new(@namespace, @setup_setting)
              .execute
        rescue ActiveRecord::QueryCanceled => e # rubocop:disable Database/RescueQueryCanceled -- graceful degradation when pipeline existence check times out
          Gitlab::ErrorTracking.track_exception(e, group_id: @namespace.id)
          @has_pipelines_since_setup = false
        end

        @export_variable = observability_export_variable
        return
      end

      return unless provisioning?

      @setup_setting = @namespace.build_observability_group_o11y_setting(o11y_service_name: @namespace.id)
    end
    # rubocop:enable Gitlab/ModuleWithInstanceVariables

    private

    # @note Setup details belong to the covering group's tenant, so they need the same access as its portal.
    def setup_details_visible?(covering_group)
      covering_group.nil? || Ability.allowed?(current_user, :read_observability_portal, covering_group)
    end

    def provisioning?
      params.permit(:provisioning)[:provisioning] == 'true'
    end

    # Subclasses must define:
    #   observability_namespace - the Group or personal Namespace
    #   observability_export_variable - the GITLAB_OBSERVABILITY_EXPORT variable to show, or nil
    def observability_namespace
      raise NotImplementedError
    end

    # Subclasses must define:
    #   observability_context_label - "group" or "project", used for tracking
    def observability_context_label
      raise NotImplementedError
    end
  end
end
