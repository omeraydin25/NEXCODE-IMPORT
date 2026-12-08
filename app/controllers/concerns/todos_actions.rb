# frozen_string_literal: true

module TodosActions
  extend ActiveSupport::Concern

  def create
    todo = TodoService.new.mark_todo(issuable, current_user)
    todos_finder = TodosFinder.new(users: current_user, state: :pending, organization_id: Current.organization.id)

    render json: {
      count: todos_finder.execute.count,
      delete_path: dashboard_todo_path(todo)
    }
  end
end
