# frozen_string_literal: true

module EE
  module Resolvers
    module WorkItems
      module DescriptionTemplateContentResolver
        extend ActiveSupport::Concern
        extend ::Gitlab::Utils::Override
        include ::WorkItems::DescriptionTemplateDefaults

        override :resolve
        def resolve(template_content_input:)
          if template_content_input[:name] == DEFAULT_SETTINGS_TEMPLATE_NAME
            return resolve_settings_default_template(template_content_input)
          end

          super
        end

        private

        def resolve_settings_default_template(template_content_input)
          project = ::Project.find_by_id(template_content_input[:project_id])
          return unless project

          authorize!(project.project_namespace)

          return unless project.issues_template.present?

          template = SettingsDefaultTemplate.new(
            content: project.issues_template,
            project_id: project.id
          )

          with_token_boundary(template, settings_default_template_boundary(project, template_content_input))
        end

        def settings_default_template_boundary(project, template_content_input)
          from_namespace = template_content_input[:from_namespace]
          target_namespace = find_target_namespace(from_namespace) if from_namespace
          return project unless target_namespace && authorized_resource?(target_namespace)
          return project unless inherits_template_project?(target_namespace, project)

          token_boundary_for(target_namespace)
        end

        override :authorize_template!
        def authorize_template!(template_project, from_namespace)
          target_namespace = find_target_namespace(from_namespace) if from_namespace

          # If the instance wide default template repository is this one, we don't need to authorize. Assume that all
          # users in the instance can read the template. A fine-grained token is checked on the namespace using it,
          # so a fromNamespace that names no project or group leaves no boundary and the token is refused.
          if ::License.feature_available?(:custom_file_templates) &&
              ::Gitlab::CurrentSettings.file_template_project == template_project
            return from_namespace ? token_boundary_for(target_namespace) : template_project
          end

          # If a target namespace is provided, we'll check if:
          # * The current user can read this namespace
          # * The checked_file_template_project of any ancestor of this namespace is the template's project
          if from_namespace
            authorize!(target_namespace)

            if inherits_template_project?(target_namespace, template_project)
              return token_boundary_for(target_namespace)
            end
          end

          # If we didn't return from the above 2 checks, check if we can at least read the namespace of the project
          # related to the template
          super
        end

        def inherits_template_project?(namespace, template_project)
          namespace.self_and_ancestors(skope: ::Namespace).any? do |n|
            n.checked_file_template_project&.id == template_project.id
          end
        end

        def find_target_namespace(full_path)
          namespace = Routable.find_by_full_path(full_path)
          namespace.is_a?(Project) ? namespace.project_namespace : namespace
        end
      end
    end
  end
end
