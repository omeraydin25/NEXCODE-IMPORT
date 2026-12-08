# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/api/list_endpoint_pagination'

RSpec.describe RuboCop::Cop::API::ListEndpointPagination, :config, feature_category: :api do
  let(:cop_config) { { 'PaginationParams' => ['work_items_list_params'] } }

  it 'registers an offense for a list route without pagination' do
    expect_offense(<<~RUBY)
      desc 'List things' do
        success Entities::Thing
        is_array true
      end
      params do
        requires :id, type: Integer
      end
      route_setting :authorization, permissions: :read_thing
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
        present things, with: Entities::Thing
      end
    RUBY
  end

  it 'registers an offense when is_array is a success option' do
    expect_offense(<<~RUBY)
      desc 'List things', success: { code: 200, model: Entities::Thing, is_array: true }
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
      end
    RUBY
  end

  it 'registers an offense when the route paginates without declaring params' do
    expect_offense(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
        present paginate(things), with: Entities::Thing
      end
    RUBY
  end

  it 'does not register an offense when the route uses :pagination' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        use :pagination
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for cursor pagination' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        use :work_items_cursor_pagination_params
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for a set named in PaginationParams' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        use :work_items_list_params
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for a same-file set that includes pagination' do
    expect_no_offenses(<<~RUBY)
      helpers do
        params :base_params do
          use :pagination
        end

        params :list_params do
          use :base_params
        end
      end

      desc 'List things' do
        is_array true
      end
      params do
        use :list_params
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense when an enclosing namespace uses pagination' do
    expect_no_offenses(<<~RUBY)
      params do
        use :pagination
      end
      resource :projects do
        desc 'List things' do
          is_array true
        end
        get ':id/things' do
        end
      end
    RUBY
  end

  it 'registers an offense when pagination belongs to an earlier route' do
    expect_offense(<<~RUBY)
      params do
        use :pagination
      end
      get 'other' do
      end

      desc 'List things' do
        is_array true
      end
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
      end
    RUBY
  end

  it 'does not register an offense when use lists several sets' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        use :sorting, :pagination
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for a set that includes a set defined later in the file' do
    expect_no_offenses(<<~RUBY)
      helpers do
        params :list_params do
          use :base_params
        end

        params :empty_params do
        end

        params :base_params do
          use :pagination
        end
      end

      desc 'List things' do
        is_array true
      end
      params do
        use :list_params
      end
      get 'things' do
      end
    RUBY
  end

  it 'registers an offense when another block separates the params from the route' do
    expect_offense(<<~RUBY)
      params do
        use :pagination
      end
      helpers do
      end
      desc 'List things' do
        is_array true
      end
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
      end
    RUBY
  end

  it 'does not register an offense for a per_page param with a values range' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        optional :cursor, type: String
        optional :per_page, type: Integer, values: 1..100, default: 20
      end
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for a same-file set that declares a capped per_page' do
    expect_no_offenses(<<~RUBY)
      helpers do
        params :keyset_params do
          optional :cursor, type: String
          optional :per_page, type: Integer, values: 1..100
        end
      end

      desc 'List things' do
        is_array true
      end
      params do
        use :keyset_params
      end
      get 'things' do
      end
    RUBY
  end

  it 'registers an offense for a per_page param without a values range' do
    expect_offense(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        optional :per_page, type: Integer, except_values: [0]
      end
      get 'things' do
      ^^^^^^^^^^^^ List routes must paginate. [...]
      end
    RUBY
  end

  it 'skips statements that are not blocks or calls between params and the route' do
    expect_no_offenses(<<~RUBY)
      desc 'List things' do
        is_array true
      end
      params do
        use :pagination
      end
      limit = 5
      get 'things' do
      end
    RUBY
  end

  it 'registers an offense for a list route in a namespace with no siblings' do
    expect_offense(<<~RUBY)
      class Things < Base
        resource :things do
          desc 'List things' do
            is_array true
          end
          get do
          ^^^ List routes must paginate. [...]
          end
        end
      end
    RUBY
  end

  it 'does not register an offense for a route with no desc' do
    expect_no_offenses(<<~RUBY)
      get 'things' do
      end
    RUBY
  end

  it 'does not register an offense for a route that does not return a list' do
    expect_no_offenses(<<~RUBY)
      desc 'Get a thing' do
        success Entities::Thing
      end
      get 'things/:id' do
      end
    RUBY
  end

  it 'does not register an offense for non-GET routes' do
    expect_no_offenses(<<~RUBY)
      desc 'Create things' do
        is_array true
      end
      post 'things' do
      end
    RUBY
  end
end
