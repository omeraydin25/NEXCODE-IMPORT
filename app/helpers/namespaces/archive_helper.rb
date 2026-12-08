# frozen_string_literal: true

module Namespaces
  module ArchiveHelper
    include NamespaceHelper
    include Gitlab::Utils::StrongMemoize

    def show_archived_banner?(namespace)
      return false unless namespace

      namespace.persisted? && namespace.self_or_ancestors_archived?
    end

    def archived_banner_message(namespace)
      return with_archived_ancestor_banner_message(namespace) if archived_ancestor(namespace)

      no_archived_ancestor_banner_message(namespace)
    end

    # @return [Hash, nil] a link to the unarchive setting, for people who can use it
    def archived_banner_action(namespace)
      archived = archived_ancestor(namespace) || namespace

      if archived.is_a?(Group)
        return unless can?(current_user, :archive_group, archived)

        { text: _('Unarchive group'), path: edit_group_path(archived, anchor: 'unarchive-settings') }
      elsif can?(current_user, :archive_project, archived)
        { text: _('Unarchive project'), path: edit_project_path(archived, anchor: 'unarchive-settings') }
      end
    end

    def archived_banner_message_mobile(namespace)
      return with_archived_ancestor_banner_message_mobile(namespace) if archived_ancestor(namespace)

      messages = {
        group: _('This group is %{strong_open}read-only%{strong_close}.'),
        project: _('This project is %{strong_open}read-only%{strong_close}.')
      }

      message = message_for_namespace(namespace, messages)
      safe_format(message, tag_pair(tag.strong, :strong_open, :strong_close))
    end

    private

    def no_archived_ancestor_banner_message(namespace)
      messages = {
        group: _(
          'This group is archived. Its subgroups, projects, and data are %{strong_open}read-only%{strong_close}.'
        ),
        project: _('This project is archived. Its data is %{strong_open}read-only%{strong_close}.')
      }

      message = message_for_namespace(namespace, messages)
      safe_format(message, tag_pair(tag.strong, :strong_open, :strong_close))
    end

    def with_archived_ancestor_banner_message(namespace)
      messages = {
        group: _('The %{group_name} group is archived. ' \
          'This group and its data are %{strong_open}read-only%{strong_close}.'),
        project: _('The %{group_name} group is archived. ' \
          'This project and its data are %{strong_open}read-only%{strong_close}.')
      }

      message = message_for_namespace(namespace, messages)
      safe_format(message, tag_pair(tag.strong, :strong_open, :strong_close),
        group_name: archived_ancestor(namespace).name)
    end

    def with_archived_ancestor_banner_message_mobile(namespace)
      messages = {
        group: _('The %{group_name} group is archived. This group is %{strong_open}read-only%{strong_close}.'),
        project: _('The %{group_name} group is archived. This project is %{strong_open}read-only%{strong_close}.')
      }

      message = message_for_namespace(namespace, messages)
      safe_format(message, tag_pair(tag.strong, :strong_open, :strong_close),
        group_name: archived_ancestor(namespace).name)
    end

    # @note Returns the topmost archived group, because groups and projects below it can't be unarchived first.
    #   Memoized because the alert asks for it up to three times per render.
    def archived_ancestor(namespace)
      strong_memoize_with(:archived_ancestor, namespace) do
        namespace.ancestors(hierarchy_order: :desc).self_archived.first
      end
    end
  end
end
