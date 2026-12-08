# frozen_string_literal: true

FactoryBot.define do
  factory :todo_review_link, class: 'Todos::ReviewLink' do
    todo { association(:todo, :review_submitted) }
    project { todo.project }
    review do
      review_merge_request = if todo.target.is_a?(MergeRequest)
                               todo.target
                             else
                               association(:merge_request, **{ source_project: todo.project }.compact)
                             end

      association(:review, project: todo.project, author: todo.author, merge_request: review_merge_request)
    end
  end
end
