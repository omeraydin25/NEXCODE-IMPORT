# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Gitlab::Graphql::Present::FieldExtension do
  include GraphqlHelpers

  let_it_be(:user) { create(:user) }

  let(:object) { double(value: 'foo') }
  let(:owner) { fresh_object_type }
  let(:field_name) { 'value' }
  let(:field) do
    ::Types::BaseField.new(name: field_name, type: GraphQL::Types::String, null: true, owner: owner)
  end

  let(:base_presenter) do
    Class.new(SimpleDelegator) do
      def initialize(object, **options)
        super(object)
        @object = object
        @options = options
      end
    end
  end

  def resolve_value
    resolve_field(field, object, current_user: user, object_type: owner)
  end

  context 'when the object does not declare a presenter' do
    it 'does not affect normal resolution' do
      expect(resolve_value).to eq 'foo'
    end
  end

  context 'when the field is declared on an interface, and implemented by a presenter' do
    let(:interface) do
      Module.new do
        include ::Types::BaseInterface

        field :interface_field, GraphQL::Types::String, null: true
      end
    end

    let(:implementation) do
      type = fresh_object_type('Concrete')
      type.present_using(concrete_impl)
      type.implements(interface)
      type
    end

    def concrete_impl
      Class.new(base_presenter) do
        def interface_field
          'made of concrete'
        end
      end
    end

    it 'resolves the interface field using the implementation from the presenter' do
      field = ::Types::BaseField.new(name: :interface_field, type: GraphQL::Types::String, null: true, owner: interface)
      value = resolve_field(field, object, object_type: implementation)

      expect(value).to eq 'made of concrete'
    end

    context 'when the implementation is inherited' do
      it 'resolves the interface field using the implementation from the presenter' do
        subclass = Class.new(implementation) { graphql_name 'Subclass' }
        field = ::Types::BaseField.new(name: :interface_field, type: GraphQL::Types::String, null: true, owner: interface)
        value = resolve_field(field, object, object_type: subclass)

        expect(value).to eq 'made of concrete'
      end
    end
  end

  describe 'interactions with inheritance' do
    def parent
      type = fresh_object_type('Parent')
      type.present_using(provide_foo)
      type.field :foo, ::GraphQL::Types::Int, null: true
      type.field :value, ::GraphQL::Types::String, null: true
      type
    end

    def child
      type = Class.new(parent)
      type.graphql_name 'Child'
      type.present_using(provide_bar)
      type.field :bar, ::GraphQL::Types::Int, null: true
      type
    end

    def provide_foo
      Class.new(base_presenter) do
        def foo
          100
        end
      end
    end

    def provide_bar
      Class.new(base_presenter) do
        def bar
          101
        end
      end
    end

    it 'can resolve value, foo and bar' do
      type = child
      value = resolve_field(:value, object, object_type: type)
      foo = resolve_field(:foo, object, object_type: type)
      bar = resolve_field(:bar, object, object_type: type)

      expect([value, foo, bar]).to eq ['foo', 100, 101]
    end
  end

  describe 'reusing presenters across the fields of one object' do
    let(:built) { [] }

    before do
      stub_feature_flags(graphql_reuse_presenters: true)
    end

    def counting_presenter(methods)
      counter = built

      Class.new(base_presenter) do
        define_method(:initialize) do |subject, **options|
          counter << self.class
          super(subject, **options)
        end

        methods.each { |name, value| define_method(name) { value } }
      end
    end

    def query_type_for(type)
      thing = object

      Class.new(::Types::BaseObject) do
        graphql_name 'Query'
        field :thing, type, null: true

        define_method(:thing) { thing }
      end
    end

    def two_field_type
      type = fresh_object_type('Presented')
      type.present_using(counting_presenter(value: 'foo', other_value: 'bar'))
      type.field :value, ::GraphQL::Types::String, null: true
      type.field :other_value, ::GraphQL::Types::String, null: true
      type
    end

    it 'builds one presenter per object, not one per field' do
      result = execute_query(query_type_for(two_field_type), graphql: '{ thing { value otherValue } }')

      expect(result.to_h['data']).to eq('thing' => { 'value' => 'foo', 'otherValue' => 'bar' })
      expect(built.size).to eq 1
    end

    it 'builds a presenter per presenter class when fields are owned by different types' do
      parent_type = fresh_object_type('Parent')
      parent_type.present_using(counting_presenter(value: 'foo', foo: 100))
      parent_type.field :value, ::GraphQL::Types::String, null: true
      parent_type.field :foo, ::GraphQL::Types::Int, null: true

      child_type = Class.new(parent_type) { graphql_name 'Child' }
      child_type.present_using(counting_presenter(bar: 101))
      child_type.field :bar, ::GraphQL::Types::Int, null: true

      result = execute_query(query_type_for(child_type), graphql: '{ thing { value foo bar } }')

      expect(result.to_h['data']).to eq('thing' => { 'value' => 'foo', 'foo' => 100, 'bar' => 101 })
      expect(built.size).to eq 2
      expect(built.uniq.size).to eq 2
    end

    it 'builds a presenter for every field when the type opts out of reuse' do
      type = fresh_object_type('Presented')
      type.present_using(counting_presenter(value: 'foo', other_value: 'bar'), reuse: false)
      type.field :value, ::GraphQL::Types::String, null: true
      type.field :other_value, ::GraphQL::Types::String, null: true
      child_type = Class.new(type) { graphql_name 'Child' }

      result = execute_query(query_type_for(child_type), graphql: '{ thing { value otherValue } }')

      expect(result.to_h['data']).to eq('thing' => { 'value' => 'foo', 'otherValue' => 'bar' })
      expect(built.size).to eq 2
    end

    it 'builds a presenter per current user, which granular token authorization scopes per field' do
      type = two_field_type
      instance = type.authorized_new(object, query_context(user: user))

      for_user = instance.present(type, { current_user: user })
      anonymous = instance.present(type, { current_user: nil })
      for_user_again = instance.present(type, { current_user: user })

      expect(built.size).to eq 2
      expect(anonymous).not_to be(for_user)
      expect(for_user_again).to be(for_user)
    end

    context 'when the graphql_reuse_presenters feature flag is disabled' do
      before do
        stub_feature_flags(graphql_reuse_presenters: false)
      end

      it 'builds a presenter for every field' do
        result = execute_query(query_type_for(two_field_type), graphql: '{ thing { value otherValue } }')

        expect(result.to_h['data']).to eq('thing' => { 'value' => 'foo', 'otherValue' => 'bar' })
        expect(built.size).to eq 2
      end

      it 'builds a presenter for every call, whatever the current user' do
        type = two_field_type
        instance = type.authorized_new(object, query_context(user: user))

        first = instance.present(type, { current_user: user })
        second = instance.present(type, { current_user: user })

        expect(built.size).to eq 2
        expect(second).not_to be(first)
      end
    end
  end

  shared_examples 'calling the presenter method' do
    it 'calls the presenter method' do
      expect(resolve_value).to eq presenter.new(object, current_user: user).send(field_name)
    end
  end

  context 'when the object declares a presenter' do
    before do
      owner.present_using(presenter)
    end

    context 'when the presenter overrides the original method' do
      def twice
        Class.new(base_presenter) do
          def value
            @object.value * 2
          end
        end
      end

      let(:presenter) { twice }

      it_behaves_like 'calling the presenter method'
    end

    context 'when the presenter provides a new method' do
      def presenter
        Class.new(base_presenter) do
          def current_username
            "Hello #{@options[:current_user]&.username} from the presenter!"
          end
        end
      end

      context 'when we select the original field' do
        it 'is unaffected' do
          expect(resolve_value).to eq 'foo'
        end
      end

      context 'when we select the new field' do
        let(:field_name) { 'current_username' }

        it_behaves_like 'calling the presenter method'
      end
    end
  end
end
