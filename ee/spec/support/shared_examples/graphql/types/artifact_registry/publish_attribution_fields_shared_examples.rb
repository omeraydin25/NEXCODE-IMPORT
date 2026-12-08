# frozen_string_literal: true

using RSpec::Parameterized::TableSyntax

RSpec.shared_examples 'Artifact Registry publish attribution fields' do |milestone:|
  where(:field_name, :type_name, :field_milestone) do
    'createdBy'  | 'UserCore' | milestone
    'project'    | 'Project'  | milestone
    'commitSha'  | 'String'   | milestone
    'commitPath' | 'String'   | milestone
    'job'        | 'CiJob'    | '19.7'
  end

  with_them do
    it 'renders the field as a nullable experiment of the declared type', :aggregate_failures do
      field = described_class.fields[field_name]

      expect(field.type.unwrap.graphql_name).to eq(type_name)
      expect(field.type).to be_nullable
      expect(field.deprecation_reason).to eq("Status: Experiment. Introduced in GitLab #{field_milestone}.")
    end
  end
end
