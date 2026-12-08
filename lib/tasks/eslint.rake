# frozen_string_literal: true

unless Rails.env.production?
  desc "GitLab | Run ESLint"
  task eslint: ['yarn:install'] do
    abort('rake eslint failed') unless system('yarn run lint:eslint:all')
  end
end
