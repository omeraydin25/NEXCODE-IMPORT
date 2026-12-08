# frozen_string_literal: true

require 'rubocop_spec_helper'
require_relative '../../../../rubocop/cop/api/paginated_endpoint_is_array'

RSpec.describe RuboCop::Cop::API::PaginatedEndpointIsArray, :config, feature_category: :api do
  let(:msg) do
    'Routes that paginate must declare `is_array true` in their desc block. ' \
      'https://docs.gitlab.com/development/api_styleguide/#defining-endpoint-success'
  end

  context 'when the route presents a paginated list' do
    it 'registers an offense and adds is_array to the direct form' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success Entities::Thing
          tags %w[things]
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present paginate(things), with: Entities::Thing
        end
      RUBY

      expect_correction(<<~RUBY)
        desc 'List things' do
          success Entities::Thing
          is_array true
          tags %w[things]
        end
        get 'things' do
          present paginate(things), with: Entities::Thing
        end
      RUBY
    end

    it 'registers an offense and adds is_array to the hash form' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success code: 200, model: Entities::Thing
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present paginate_with_strategies(things), with: Entities::Thing
        end
      RUBY

      expect_correction(<<~RUBY)
        desc 'List things' do
          success code: 200, model: Entities::Thing, is_array: true
        end
        get 'things' do
          present paginate_with_strategies(things), with: Entities::Thing
        end
      RUBY
    end

    it 'does not correct a success that lists several responses' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success [{ code: 200, model: Entities::Thing }, { code: 200, model: Entities::Other }]
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present paginate(things), with: Entities::Thing
        end
      RUBY

      expect_no_corrections
    end

    it 'does not correct a desc without success' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          tags %w[things]
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present paginate(things), with: Entities::Thing
        end
      RUBY

      expect_no_corrections
    end

    it 'does not correct a success that only splats a hash' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success(**THING_RESPONSE)
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present paginate(things), with: Entities::Thing
        end
      RUBY

      expect_no_corrections
    end
  end

  context 'when the route only declares pagination params' do
    it 'registers an offense when params comes before desc' do
      expect_offense(<<~RUBY, msg: msg)
        params do
          use :pagination
        end
        desc 'List things' do
          success Entities::Thing
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present finder.execute, with: Entities::Thing
        end
      RUBY
    end

    it 'registers an offense for a helper whose name contains pagination' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success Entities::Thing
        end
        params do
          use :work_items_cursor_pagination_params
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present finder.execute, with: Entities::Thing
        end
      RUBY
    end

    it 'registers an offense without a correction' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success Entities::Thing
        end
        params do
          use :pagination
        end
        route_setting :authorization, permissions: :read_thing
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          present finder.execute, with: Entities::Thing
        end
      RUBY

      expect_no_corrections
    end
  end

  context 'when the route paginates through another helper' do
    it 'registers an offense' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success Entities::Thing
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
          page = things.keyset_paginate(cursor: params[:cursor])
          present page.records, with: Entities::Thing
        end
      RUBY
    end
  end

  context 'when the desc block declares is_array' do
    it 'does not register an offense for the direct form' do
      expect_no_offenses(<<~RUBY)
        desc 'List things' do
          success Entities::Thing
          is_array true
        end
        get 'things' do
          present paginate(things), with: Entities::Thing
        end
      RUBY
    end

    it 'does not register an offense for the hash form' do
      expect_no_offenses(<<~RUBY)
        desc 'List things' do
          success [{ code: 200, model: Entities::Thing, is_array: true }]
        end
        params do
          use :pagination
        end
        get 'things' do
          present paginate(things), with: Entities::Thing
        end
      RUBY
    end
  end

  context 'when the route has an empty body' do
    it 'registers an offense without a correction when params declare pagination' do
      expect_offense(<<~RUBY, msg: msg)
        desc 'List things' do
          success Entities::Thing
        end
        params do
          use :pagination
        end
        get 'things' do
        ^^^^^^^^^^^^ %{msg}
        end
      RUBY

      expect_no_corrections
    end

    it 'does not register an offense without pagination params' do
      expect_no_offenses(<<~RUBY)
        desc 'List things' do
          success Entities::Thing
        end
        get 'things' do
        end
      RUBY
    end
  end

  context 'when the route does not paginate' do
    it 'does not register an offense' do
      expect_no_offenses(<<~RUBY)
        desc 'Get a thing' do
          success Entities::Thing
        end
        get 'things/:id' do
          present thing, with: Entities::Thing
        end
      RUBY
    end
  end

  context 'when the only desc belongs to an earlier route' do
    it 'does not register an offense' do
      expect_no_offenses(<<~RUBY)
        desc 'Get a thing' do
          success Entities::Thing
        end
        get 'things/:id' do
          present thing, with: Entities::Thing
        end

        params do
          use :pagination
        end
        get 'things' do
          present finder.execute, with: Entities::Thing
        end
      RUBY
    end
  end

  context 'when the route has no desc block' do
    it 'does not register an offense' do
      expect_no_offenses(<<~RUBY)
        params do
          use :pagination
        end
        get 'things' do
          present paginate(things), with: Entities::Thing
        end
      RUBY
    end
  end
end
