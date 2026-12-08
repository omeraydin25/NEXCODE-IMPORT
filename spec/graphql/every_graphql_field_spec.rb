# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Every GraphQL field', feature_category: :api do
  context 'with feature categories' do
    # Not `let_it_be`: its default deep freeze would freeze the shared GitlabSchema field objects.
    let(:feature_categories) { Gitlab::FeatureCategories.default.categories.to_set }

    let(:fields) do
      GitlabSchema.types.values.flat_map do |type|
        next [] if type.introspection? || !type.kind.fields?

        type.fields.values
      end
    end

    it 'recognizes the feature categories' do
      fields_with_unknown_category = fields.flat_map do |field|
        # Also check the resolver and owner, so a category overridden by the field is still validated.
        used_categories = [field, field.resolver, field.owner].filter_map { |source| source.try(:feature_category) }

        used_categories.uniq.filter_map do |used_category|
          next if used_category == 'not_owned' || feature_categories.include?(used_category)

          ["#{field.owner.graphql_name}.#{field.graphql_name}", used_category]
        end
      end

      expect(fields_with_unknown_category).to be_empty,
        "#{fields_with_unknown_category.first(10)} had an unknown category"
    end
  end
end
