# frozen_string_literal: true

FactoryBot.define do
  factory :sbom_graph_path, class: 'Sbom::GraphPath' do
    ancestor { association(:sbom_occurrence, **@overrides.slice(:project).compact) }
    descendant { association(:sbom_occurrence, project: ancestor.project) }
    project { ancestor.project }
    path_length { 1 }
  end
end
