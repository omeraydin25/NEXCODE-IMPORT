# frozen_string_literal: true

# A user in organization_a with a project, a group and a parentless to-do in each of two organizations.
# Pass `isolated: true` to make organization_a a real isolated Organization.
RSpec.shared_context 'with to-dos in two organizations' do |isolated: false|
  let_it_be(:organization_a) { isolated ? create(:organization, :isolated) : create(:organization) }
  let_it_be(:organization_b) { create(:organization) }
  let_it_be(:todos_user) { create(:user, organization: organization_a) }

  let_it_be(:group_a) { create(:group, organization: organization_a) }
  let_it_be(:group_b) { create(:group, organization: organization_b) }
  let_it_be(:project_a) { create(:project, group: group_a) }
  let_it_be(:project_b) { create(:project, group: group_b) }
  let_it_be(:issue_a) { create(:issue, project: project_a) }
  let_it_be(:issue_b) { create(:issue, project: project_b) }

  let_it_be(:project_todo_a) do
    create(:todo, user: todos_user, author: todos_user, project: project_a, target: issue_a)
  end

  let_it_be(:project_todo_b) do
    create(:todo, user: todos_user, author: todos_user, project: project_b, target: issue_b)
  end

  let_it_be(:group_todo_a) { create(:todo, user: todos_user, author: todos_user, group: group_a, target: issue_a) }
  let_it_be(:group_todo_b) { create(:todo, user: todos_user, author: todos_user, group: group_b, target: issue_b) }

  let_it_be(:parentless_todo_a) do
    create(:todo, user: todos_user, author: todos_user, project: nil, target: create(:key, user: todos_user),
      action: Todo::SSH_KEY_EXPIRING_SOON)
  end

  let_it_be(:parentless_todo_b) do
    create(:todo, user: todos_user, author: todos_user, project: nil, target: create(:key, user: todos_user),
      action: Todo::SSH_KEY_EXPIRING_SOON).tap { |todo| todo.update_column(:organization_id, organization_b.id) }
  end

  before_all do
    group_a.add_developer(todos_user)
    group_b.add_developer(todos_user)
  end

  let(:organization_a_todos) { [project_todo_a, group_todo_a, parentless_todo_a] }
  let(:organization_b_todos) { [project_todo_b, group_todo_b, parentless_todo_b] }
end
