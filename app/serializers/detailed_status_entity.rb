# frozen_string_literal: true

class DetailedStatusEntity < Grape::Entity
  include RequestAwareEntity

  expose :icon, documentation: { type: 'string', example: 'status_success', desc: 'Name of the status icon.' }
  expose :text, documentation: { type: 'string', example: 'passed', desc: 'Status text.' }
  expose :label, documentation: { type: 'string', example: 'passed', desc: 'Status label.' }
  expose :group, documentation: { type: 'string', example: 'success', desc: 'Status group.' }
  expose :status_tooltip, as: :tooltip,
    documentation: { type: 'string', example: 'passed', desc: 'Status tooltip text.' }
  expose :has_details?, as: :has_details,
    documentation: { type: 'boolean', example: true, desc: 'If `true`, a detailed view is available.' }
  expose :details_path,
    documentation: {
      type: 'string', example: '/test-group/test-project/-/pipelines/287', desc: 'Path to the detailed view.'
    }

  expose :illustration, documentation: {
    type: 'object',
    desc: 'Illustration for the status, with `image`, `size`, `title` and `content`.',
    example: {
      "image" => "illustrations/empty-state/empty-job-not-triggered-md.svg",
      "size" => "",
      "title" => "This job has not been triggered yet",
      "content" => "This job depends on upstream jobs that need to succeed in order for this job to be triggered"
    }
  } do |status|
    illustration = {
      image: ActionController::Base.helpers.image_path(status.illustration[:image])
    }
    illustration = status.illustration.merge(illustration)

    illustration
  rescue NotImplementedError
    # ignored
  end

  expose :favicon,
    documentation: { type: 'string',
                     example: '/assets/ci_favicons/favicon_status_success.png',
                     desc: 'Path to the status favicon.' } do |status|
    Gitlab::Favicon.ci_status_overlay(status.favicon)
  end

  expose :action, if: ->(status, options) {
    return false if options[:disable_stage_actions] && status&.subject.is_a?(Ci::Stage)

    status&.has_action?
  } do
    expose :action_icon, as: :icon, documentation: { type: 'string', example: 'cancel', desc: 'Icon of the action.' }
    expose :action_title, as: :title, documentation: { type: 'string', example: 'Cancel', desc: 'Title of the action.' }
    expose :action_path, as: :path,
      documentation: { type: 'string', example: '/namespace1/project1/-/jobs/2/cancel', desc: 'Path of the action.' }
    expose :action_method, as: :method,
      documentation: { type: 'string', example: 'post', desc: 'HTTP method of the action.' }
    expose :action_button_title, as: :button_title,
      documentation: { type: 'string', example: 'Cancel this job', desc: 'Button title of the action.' }
    expose :confirmation_message, as: :confirmation_message,
      documentation: { type: 'string', example: 'Are you sure?', desc: 'Confirmation message of the action.' }
  end
end
