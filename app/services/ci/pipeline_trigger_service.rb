# frozen_string_literal: true

module Ci
  class PipelineTriggerService < BaseService
    include Gitlab::Utils::StrongMemoize
    include Services::ReturnServiceResponses
    include Ci::DownstreamPipelineHelpers

    PAYLOAD_VARIABLE_KEY = 'TRIGGER_PAYLOAD'
    REQUEST_BODY_VARIABLE_KEY = 'TRIGGER_REQUEST_BODY'

    # @param project [Project]
    # @return [Array<String>] keys of the variables that this service generates
    def self.generated_variable_keys(project)
      return [PAYLOAD_VARIABLE_KEY] unless request_body_variable_enabled?(project)

      [PAYLOAD_VARIABLE_KEY, REQUEST_BODY_VARIABLE_KEY]
    end

    # @param project [Project]
    # @return [Boolean]
    def self.request_body_variable_enabled?(project)
      Feature.enabled?(:ci_trigger_request_body_variable, project)
    end

    # @param request_body [Hash, nil] the parsed JSON body of the request
    def initialize(project, user = nil, params = {}, request_body: nil)
      super(project, user, params)
      @request_body = request_body
    end

    def execute
      if trigger_from_token
        set_application_context_from_trigger(trigger_from_token)
        create_pipeline_from_trigger(trigger_from_token)
      elsif job_from_token
        set_application_context_from_job(job_from_token)
        create_pipeline_from_job(job_from_token)
      end

    rescue Ci::AuthJobFinder::AuthError => e
      error(e.message, 401)
    end

    private

    attr_reader :request_body

    PAYLOAD_VARIABLE_HIDDEN_PARAMS = %i[token].freeze

    def create_pipeline_from_trigger(trigger)
      # this check is to not leak the presence of the project if user cannot read it
      return unless trigger.project == project
      return unless can?(trigger.owner, :read_project, project)
      return reserved_variable_error if reserved_variable_passed?

      response = Ci::CreatePipelineService
        .new(project, trigger.owner, ref: params[:ref], variables_attributes: variables)
        .execute(:trigger, ignore_skip_ci: true, inputs: inputs, trigger: trigger, trigger_api_request: true)

      pipeline_service_response(response.payload)
    end

    def pipeline_service_response(pipeline)
      if pipeline.created_successfully?
        success(pipeline: pipeline)
      elsif pipeline.persisted?
        err = pipeline.errors.messages.presence || pipeline.failure_reason.presence || 'Could not create pipeline'
        error(err, :unprocessable_entity)
      else
        error(pipeline.errors.messages, :bad_request)
      end
    end

    def trigger_from_token
      strong_memoize(:trigger) do
        Ci::Trigger.find_by_token(params[:token].to_s)
      end
    end

    def create_pipeline_from_job(job)
      # this check is to not leak the presence of the project if user cannot read it
      return unless can?(job.user, :read_project, project)
      return reserved_variable_error if reserved_variable_passed?

      response = Ci::CreatePipelineService
        .new(project, job.user, ref: params[:ref], variables_attributes: variables)
        .execute(:pipeline, ignore_skip_ci: true, inputs: inputs, trigger_api_request: true) do |pipeline|
          source = job.sourced_pipelines.build(
            source_pipeline: job.pipeline,
            source_project: job.project,
            pipeline: pipeline,
            project: project)

          pipeline.source_pipeline = source
        end

      log_downstream_pipeline_creation(response.payload)
      pipeline_service_response(response.payload)
    end

    def job_from_token
      strong_memoize(:job) do
        Ci::AuthJobFinder.new(token: params[:token].to_s).execute!
      end
    end

    def inputs
      params[:inputs]
    end

    def variables
      param_variables + [payload_variable, request_body_variable].compact
    end

    def param_variables
      params[:variables].to_h.map do |key, value|
        { key: key, value: value }
      end
    end

    def payload_variable
      { key: PAYLOAD_VARIABLE_KEY,
        value: Gitlab::Json.dump(params.except(*PAYLOAD_VARIABLE_HIDDEN_PARAMS)),
        variable_type: :file,
        raw: true }
    end

    def request_body_variable
      return unless request_body_variable_enabled?
      return unless request_body.is_a?(Hash)

      { key: REQUEST_BODY_VARIABLE_KEY,
        value: Gitlab::Json.dump(request_body.except(*PAYLOAD_VARIABLE_HIDDEN_PARAMS.map(&:to_s))),
        variable_type: :file,
        raw: true }
    end

    # @note Without a JSON body the variable is not generated, so a user-set value would skip the
    #   pipeline variables permission check that exempts generated variables.
    def reserved_variable_passed?
      request_body_variable_enabled? && params[:variables].to_h.key?(REQUEST_BODY_VARIABLE_KEY)
    end

    def reserved_variable_error
      error("#{REQUEST_BODY_VARIABLE_KEY} is a reserved variable name", :bad_request)
    end

    def request_body_variable_enabled?
      self.class.request_body_variable_enabled?(project)
    end
    strong_memoize_attr :request_body_variable_enabled?

    def set_application_context_from_trigger(trigger)
      Gitlab::ApplicationContext.push(
        user: trigger.owner,
        project: trigger.project
      )
    end

    def set_application_context_from_job(job)
      Gitlab::ApplicationContext.push(
        user: job.user,
        project: job.project,
        runner: job.runner
      )
    end
  end
end
