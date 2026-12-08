# frozen_string_literal: true

module EE
  module NotesHelper
    extend ::Gitlab::Utils::Override

    override :notes_url
    def notes_url(params = {})
      return group_epic_notes_path(@epic.group, @epic) if @epic.is_a?(Epic)

      if @vulnerability.is_a?(Vulnerability)
        return project_security_vulnerability_notes_path(@vulnerability.project, @vulnerability)
      end

      super
    end

    override :discussions_path
    def discussions_path(issuable, **params)
      return discussions_group_epic_path(issuable.group, issuable, params.merge(format: :json)) if issuable.is_a?(Epic)

      if issuable.is_a?(Vulnerability)
        return discussions_project_security_vulnerability_path(issuable.project, issuable, params.merge(format: :json))
      end

      super
    end

    def description_diff_path(issuable, version_id)
      url_helper = ::Gitlab::Routing.url_helpers

      case issuable
      when Issue
        if issuable.project.blank?
          url_helper.description_diff_group_work_item_path(issuable.resource_parent, issuable.iid, version_id)
        else
          url_helper.description_diff_project_issue_path(issuable.project, issuable, version_id)
        end
      when MergeRequest
        url_helper.description_diff_project_merge_request_path(issuable.project, issuable, version_id)
      when Epic
        url_helper.description_diff_group_epic_path(issuable.group, issuable, version_id)
      end
    end

    def delete_description_version_path(issuable, version_id)
      url_helper = ::Gitlab::Routing.url_helpers

      case issuable
      when Issue
        if issuable.project.blank?
          url_helper.delete_description_version_group_work_item_path(issuable.resource_parent, issuable.iid, version_id)
        else
          url_helper.delete_description_version_project_issue_path(issuable.project, issuable, version_id)
        end
      when MergeRequest
        url_helper.delete_description_version_project_merge_request_path(issuable.project, issuable, version_id)
      when Epic
        url_helper.delete_description_version_group_epic_path(issuable.group, issuable, version_id)
      end
    end
  end
end
