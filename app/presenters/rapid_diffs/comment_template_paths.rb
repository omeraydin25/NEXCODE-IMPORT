# frozen_string_literal: true

module RapidDiffs
  module CommentTemplatePaths
    def new_comment_template_paths
      [{
        text: _('Your comment templates'),
        href: profile_comment_templates_path
      }]
    end
  end
end

RapidDiffs::CommentTemplatePaths.prepend_mod
