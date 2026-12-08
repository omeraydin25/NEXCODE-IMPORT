# frozen_string_literal: true

require 'spec_helper'

RSpec.describe ArtifactRegistry::FiltersLists, feature_category: :artifact_registry do
  using RSpec::Parameterized::TableSyntax

  let(:received_args) { [] }

  let(:schema) do
    calls = received_args
    resolver_for = ->(search) do
      Class.new(::Resolvers::BaseResolver) do
        include ::ArtifactRegistry::FiltersLists

        type GraphQL::Types::String, null: true

        accepts_list_filters noun: 'rows', milestone: '20.1', search: search

        define_method(:resolve) do |**args|
          calls << args
          'resolved'
        end
      end
    end

    query_type = Class.new(::Types::BaseObject) do
      graphql_name 'Query'

      field :searchable_list, resolver: resolver_for.call(true)
      field :dated_list, resolver: resolver_for.call(false)
    end

    Class.new(GraphQL::Schema) { query(query_type) }
  end

  let(:searchable_query) do
    <<~GRAPHQL
      query($createdAfter: Time, $createdBefore: Time, $search: String) {
        searchableList(createdAfter: $createdAfter, createdBefore: $createdBefore, search: $search)
      }
    GRAPHQL
  end

  def execute(query, **variables)
    schema.execute(query, variables: variables.transform_keys { |key| key.to_s.camelize(:lower) }).to_h
  end

  def error_messages(result)
    Array(result['errors']).pluck('message')
  end

  it 'marks every argument an experiment from the milestone the caller passes' do
    arguments = schema.query.fields['searchableList'].arguments.values_at('createdAfter', 'createdBefore', 'search')

    expect(arguments.map(&:deprecation_reason)).to all(eq('Status: Experiment. Introduced in GitLab 20.1.'))
  end

  describe 'the date filters' do
    it 'forwards both as times under the client keywords', :aggregate_failures do
      result = execute(searchable_query,
        created_after: '2026-10-28T09:15:30.250Z', created_before: '2026-11-27T12:00:00+02:00')

      expect(result['errors']).to be_nil
      expect(received_args.sole).to eq(
        created_after: Time.utc(2026, 10, 28, 9, 15, 30.25r),
        created_before: Time.utc(2026, 11, 27, 10)
      )
    end

    it 'declares both on a list that takes no search, and no search argument', :aggregate_failures do
      result = execute(<<~GRAPHQL, created_after: '2026-10-28T09:15:30Z')
        query($createdAfter: Time) { datedList(createdAfter: $createdAfter, createdBefore: null) }
      GRAPHQL

      expect(result['errors']).to be_nil
      expect(received_args.sole).to eq(created_after: Time.utc(2026, 10, 28, 9, 15, 30), created_before: nil)

      result = execute('query { datedList(search: "latest") }')

      expect(error_messages(result)).to include("Field 'datedList' doesn't accept argument 'search'")
    end

    it 'passes no filter key when none is given' do
      execute('query { datedList }')

      expect(received_args.sole).to eq({})
    end
  end

  describe 'the search filter' do
    context 'with a term Artifact Registry refuses' do
      where(:case_name, :search) do
        'empty'                     | ''
        '256 ASCII characters'      | ('a' * 256)
        '86 three-byte characters'  | ("\u20AC" * 86)
        'a NUL'                     | "core\u0000"
        'a tab'                     | "core\t1"
        'a DEL'                     | "core\u007F"
        'a unit separator (0x1F)'   | "core\u001F"
        'invalid UTF-8'             | "core\xFF".dup.force_encoding(Encoding::UTF_8)
        'an ISO-8859-1 tagged 0xFF' | "core\xFF".dup.force_encoding(Encoding::ISO_8859_1)
        'an encoded lone surrogate' | "\xED\xA0\x80".dup.force_encoding(Encoding::UTF_8)
      end

      with_them do
        it 'refuses it as a validation error before the resolver runs', :aggregate_failures do
          result = execute(searchable_query, search: search)

          expect(error_messages(result))
            .to contain_exactly('search must be 1 to 255 bytes of valid UTF-8 with no ASCII control character')
          expect(received_args).to be_empty
        end
      end
    end

    context 'with a term Artifact Registry accepts' do
      where(:case_name, :search) do
        '255 ASCII characters'     | ('a' * 255)
        '85 three-byte characters' | ("\u20AC" * 85)
        'one character'            | 'c'
        'mixed case and spaces'    | 'Core 1.10'
        'an explicit null'         | nil
      end

      with_them do
        it 'forwards it unchanged', :aggregate_failures do
          result = execute(searchable_query, search: search)

          expect(result['errors']).to be_nil
          expect(received_args.sole).to eq(search: search)
        end
      end
    end
  end
end
