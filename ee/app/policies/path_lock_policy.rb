# frozen_string_literal: true

class PathLockPolicy < BasePolicy # rubocop:disable Gitlab/NamespacedClass
  delegate { @subject.project }

  condition(:is_author) { @user && @subject.user == @user }

  rule { is_author & can?(:_delete_authored_path_lock) }.enable :delete_path_lock
end
