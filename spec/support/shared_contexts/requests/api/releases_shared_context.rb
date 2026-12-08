# frozen_string_literal: true

RSpec.shared_context 'with releases API helpers' do
  def initialize_tags
    project.repository.add_tag(maintainer, 'v0.1', commit.id)
    project.repository.add_tag(maintainer, 'v0.2', commit.id)
  end
end
