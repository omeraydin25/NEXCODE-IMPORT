# frozen_string_literal: true

module Analytics
  module AggregationEngines
    class CodeSuggestions < Gitlab::Analytics::Aggregation::ClickHouse::Engine
      self.table_name = 'ai_code_suggestions'

      include Support::BaseAggregationScope

      STATUSES = %w[accepted rejected shown].freeze

      transient(:accepted) { sql('maxIfMerge(accepted_at) IS NOT NULL') }
      transient(:rejected) { sql('maxIfMerge(rejected_at) IS NOT NULL') }
      transient(:shown) { sql('minIfMerge(shown_at) IS NOT NULL') }

      filters do
        exact_match :user_id, :string, description: 'Filter by one or many user Global IDs',
          formatter: gid_formatter
        exact_not_match :user_id, :string,
          description: 'Exclude one or many user Global IDs.',
          formatter: gid_formatter, max_size: MAX_EXCLUSION_VALUES
        exact_match :language, :string, description: 'Filter by suggestion language'
        exact_not_match :language, :string,
          description: 'Exclude one or many suggestion languages.',
          max_size: MAX_EXCLUSION_VALUES
        exact_match :ide_name, :string, description: 'Filter by IDE name'
        exact_not_match :ide_name, :string,
          description: 'Exclude one or many IDE names.',
          max_size: MAX_EXCLUSION_VALUES
        range :timestamp, :datetime, description: 'Filter by suggestion timestamp'
      end

      dimensions do
        column :language, :string, description: 'Programming language'
        column :ide_name, :string, description: 'IDE name'
        column :user_id, :integer, description: 'User', association: true
        date_bucket :timestamp, :date, description: 'Suggestion date'
      end

      metrics do
        count description: 'Total number of suggestions'
        count :users, :integer, -> { sql('user_id') }, distinct: true, description: 'Number of unique users'

        rate :acceptance, numerator_if: transient(:accepted), denominator_if: transient(:shown),
          description: 'Share of shown suggestions that were accepted'

        sum :suggestion_size, :integer, ->(_params) {
          sql('suggestion_size')
        }, if: ->(params) {
          next unless params[:status]

          conditions = params[:status].map { |status| transient(status.to_sym).call }
          sql(conditions.join(' OR '))
        }, description: 'Total suggestions volume, optionally filtered by status',
          parameters: {
            status: { type: :string, in: STATUSES, array: true,
                      description: 'Only include suggestions with the given statuses (accepted, rejected, shown)' }
          }

        count :accepted, if: transient(:accepted), description: 'Number of accepted suggestions'
        count :rejected, if: transient(:rejected), description: 'Number of rejected suggestions'
        count :shown, if: transient(:shown), description: 'Number of shown suggestions'
      end
    end
  end
end
