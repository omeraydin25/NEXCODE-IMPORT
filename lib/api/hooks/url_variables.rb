# frozen_string_literal: true

module API
  module Hooks
    # It is important that this re-usable module is not a Grape Instance,
    # since it will be re-mounted.
    # rubocop: disable API/Base
    class UrlVariables < ::Grape::API
      params do
        requires :hook_id, type: Integer, desc: 'ID of the hook.'
        requires :key, type: String, desc: 'Key of the URL variable.'
      end
      namespace ':hook_id/url_variables' do
        desc 'Update a URL variable' do
          detail <<~TEXT
            Updates a URL variable for a specified webhook. Setting the value does not replace a literal value in
            the existing webhook URL with the placeholder. To use the variable, also update the webhook URL to
            include the `{key}` placeholder.

            To create a webhook that uses a URL variable, create the webhook with both the `url` attribute,
            including the `{key}` placeholder, and the `url_variables` attribute. To add URL variables to an
            existing webhook that has none, update the webhook with the same attributes.

            When an update changes the resulting URL, including the value of a URL variable the URL references,
            GitLab clears the custom headers. If the webhook has URL variables, GitLab also clears all URL
            variables, even the ones in the request. In this case, if the URL still contains a placeholder, the
            request returns `422 Unprocessable Entity`.

            To change the URL or a URL variable value of a webhook that has URL variables:

            1. Update the webhook with a `url` that has no placeholders.
            1. Update the webhook with the new `url` and a `url_variables` entry for each placeholder. If the
               webhook uses a secret token, include the `token` attribute, because changing the URL resets it.
            1. If the webhook uses custom headers, update the webhook with the `custom_headers` attribute to set
               them again.
          TEXT
          success code: 204
          tags ['hooks']
        end
        params do
          requires :value, type: String, desc: 'Value of the URL variable.'
        end
        given configuration[:tier] do
          route_setting :tier, configuration[:tier]
        end
        route_setting :authorization, permissions: :update_webhook_url_variable,
          boundary_type: configuration[:boundary_type]
        put ":key" do
          authorize! :update_webhook_url_variable, hook_authorization_subject

          hook = find_hook
          key = params.delete(:key)
          value = params.delete(:value)
          vars = hook.url_variables.merge(key => value)

          result = ::WebHooks::UpdateService.new(current_user).execute(hook, url_variables: vars)
          error!('Illegal key or value', 422) unless result.success?

          status :no_content
        end

        desc 'Delete a URL variable' do
          detail 'Deletes a URL variable from a specified webhook.'
          success code: 204
          tags ['hooks']
        end
        given configuration[:tier] do
          route_setting :tier, configuration[:tier]
        end
        route_setting :authorization, permissions: :delete_webhook_url_variable,
          boundary_type: configuration[:boundary_type]
        delete ":key" do
          authorize! :delete_webhook_url_variable, hook_authorization_subject

          hook = find_hook
          key = params.delete(:key)
          not_found!('URL variable') unless hook.url_variables.key?(key)

          vars = hook.url_variables.reject { |variable_key| variable_key == key }

          result = ::WebHooks::UpdateService.new(current_user).execute(hook, url_variables: vars)
          error!('Could not unset variable', 422) unless result.success?

          status :no_content
        end
      end
    end
    # rubocop: enable API/Base
  end
end
