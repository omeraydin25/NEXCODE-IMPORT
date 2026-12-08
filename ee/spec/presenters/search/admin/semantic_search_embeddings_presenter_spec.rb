# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search::Admin::SemanticSearchEmbeddingsPresenter, feature_category: :semantic_code_search do
  using RSpec::Parameterized::TableSyntax

  let(:update_allowed_in_instance) { true }
  let(:user_has_update_permission) { true }

  let(:collection_record) do
    build(
      :ai_active_context_collection,
      :code_collection,
      metadata: {
        current_indexing_embedding_model: current_model,
        next_indexing_embedding_model: next_model
      }
    )
  end

  let(:current_model) do
    {
      field: 'embeddings_v1',
      model_type: 'gitlab_managed',
      model_ref: 'text_embedding_005_vertex',
      dimensions: 32
    }
  end

  let(:next_model) do
    {
      field: 'embeddings_v2',
      model_type: 'self_hosted',
      model_ref: "123",
      dimensions: 768
    }
  end

  subject(:presenter) do
    described_class.new(
      instance_allows_user_model_selection: update_allowed_in_instance,
      user_has_update_model_permissions: user_has_update_permission,
      collection_record: collection_record
    )
  end

  describe '#user_can_update_model?' do
    where(:update_allowed_in_instance, :user_has_update_permission, :expected_result) do
      false | false | false
      true  | false | false
      false | true  | false
      true  | true  | true
    end

    with_them do
      it 'returns the expected result' do
        expect(presenter.user_can_update_model?).to be(expected_result)
      end
    end
  end

  describe '#current_model' do
    before do
      allow(::Ai::ActiveContext::Embedding).to receive(:attach_model_name).with(current_model).and_return(
        current_model.merge(model_name: 'text-embedding-005 - Vertex')
      )
    end

    it 'returns the current model with the name attached' do
      expect(presenter.current_model.symbolize_keys).to eq(
        current_model.merge(model_name: 'text-embedding-005 - Vertex')
      )
    end
  end

  describe '#next_model' do
    before do
      allow(::Ai::ActiveContext::Embedding).to receive(:attach_model_name).with(next_model).and_return(
        next_model.merge(model_name: 'Embedding Model 1')
      )
    end

    it 'returns the next model with the name attached' do
      expect(presenter.next_model.symbolize_keys).to eq(
        next_model.merge(model_name: 'Embedding Model 1')
      )
    end
  end

  describe '#form_display_model' do
    context 'if model_metadata_params is not nil' do
      subject(:presenter) do
        described_class.new(
          instance_allows_user_model_selection: update_allowed_in_instance,
          user_has_update_model_permissions: user_has_update_permission,
          collection_record: collection_record,
          model_metadata_params: model_metadata_params
        )
      end

      let(:model_metadata_params) { { model_ref: 'some-ref', model_type: 'gitlab_managed', dimensions: 32 } }

      it 'returns the model_metadata_params' do
        expect(presenter.form_display_model).to eq(model_metadata_params)
      end
    end

    context 'if model_metadata_params is nil' do
      it 'returns the next_model' do
        expect(presenter.form_display_model).to match(
          hash_including(**next_model)
        )
      end

      context 'when collection does not have a next model' do
        let(:next_model) { nil }

        it 'returns the current_model' do
          expect(presenter.form_display_model).to match(
            hash_including(**current_model)
          )
        end
      end

      context 'when collection does not have indexing models' do
        let(:current_model) { nil }
        let(:next_model) { nil }

        it 'returns nil' do
          expect(presenter.form_display_model).to be_nil
        end
      end
    end
  end

  describe '#disable_inputs?' do
    context 'when collection does not have next model' do
      where(:user_can_update_model) do
        [false, true]
      end

      with_them do
        it 'checks the user permission' do
          allow(presenter).to receive_messages(
            user_can_update_model?: user_can_update_model,
            next_model: nil
          )

          expect(presenter.disable_inputs?).to be(!user_can_update_model)
        end
      end
    end

    context 'when collection has next model' do
      where(:user_can_update_model) do
        [false, true]
      end

      with_them do
        it 'returns true' do
          allow(presenter).to receive_messages(
            user_can_update_model?: user_can_update_model,
            next_model: next_model
          )

          expect(presenter.disable_inputs?).to be(true)
        end
      end
    end
  end

  describe '#tested_model_metadata_json' do
    subject(:presenter) do
      described_class.new(
        instance_allows_user_model_selection: update_allowed_in_instance,
        user_has_update_model_permissions: user_has_update_permission,
        collection_record: collection_record,
        tested_model_metadata: tested_model_metadata
      )
    end

    context 'if tested_model_metadata is not nil' do
      let(:tested_model_metadata) { { model_ref: 'some-ref', model_type: 'gitlab_managed', dimensions: 32 } }

      it 'returns the tested_model_metadata json' do
        expect(presenter.tested_model_metadata_json).to eq(tested_model_metadata.to_json)
      end
    end

    context 'if tested_model_metadata is nil' do
      let(:tested_model_metadata) { nil }

      it 'returns nil' do
        expect(presenter.tested_model_metadata_json).to be_nil
      end
    end
  end

  describe '#models_configured?' do
    let(:test_model) { { model_ref: 'ref', field: 'field1' } }

    where(:current_model, :next_model, :expected_result) do
      nil              | nil              | false
      ref(:test_model) | nil              | true
      nil              | ref(:test_model) | true
      ref(:test_model) | ref(:test_model) | true
    end

    with_them do
      it 'returns the expected result' do
        expect(presenter.models_configured?).to be(expected_result)
      end
    end
  end

  describe '#show_batch_size_forms?' do
    where(:models_configured) do
      [false, true]
    end

    with_them do
      it 'delegates to #models_configured?' do
        allow(presenter).to receive(:models_configured?).and_return(models_configured)

        expect(presenter.show_batch_size_forms?).to be(models_configured)
      end
    end
  end

  describe 'model batch sizes editability' do
    let(:test_model) { { model_ref: 'ref', field: 'field1' } }

    where(:current_model, :next_model, :result_current_model, :result_next_model) do
      nil              | nil              | false | false
      ref(:test_model) | nil              | true  | false
      nil              | ref(:test_model) | false | true
      ref(:test_model) | ref(:test_model) | false | true
    end

    with_them do
      it 'returns the expected results' do
        expect(presenter.current_model_batch_size_editable?).to be(result_current_model)
        expect(presenter.next_model_batch_size_editable?).to be(result_next_model)
      end
    end
  end

  describe '#show_chunk_strategy_fields?' do
    where(:models_configured) do
      [false, true]
    end

    with_them do
      it 'returns the inverse of #models_configured?' do
        allow(presenter).to receive(:models_configured?).and_return(models_configured)

        expect(presenter.show_chunk_strategy_fields?).to be(!models_configured)
      end
    end
  end

  describe '#expand_embedding_model_form?' do
    subject(:presenter) do
      described_class.new(
        instance_allows_user_model_selection: update_allowed_in_instance,
        user_has_update_model_permissions: user_has_update_permission,
        collection_record: collection_record,
        force_expand_embedding_model_form: force_expand
      )
    end

    let(:force_expand) { false }

    where(:models_configured, :force_expand, :expected_result) do
      false | false | true
      false | true  | true
      true  | false | false
      true  | true  | true
    end

    with_them do
      it 'returns the expected result' do
        allow(presenter).to receive(:models_configured?).and_return(models_configured)

        expect(presenter.expand_embedding_model_form?).to be(expected_result)
      end
    end

    context 'when force_expand_embedding_model_form is not given' do
      let(:default_presenter) do
        described_class.new(
          instance_allows_user_model_selection: update_allowed_in_instance,
          user_has_update_model_permissions: user_has_update_permission,
          collection_record: collection_record
        )
      end

      it 'defaults to false, so a configured collection stays collapsed' do
        expect(default_presenter.expand_embedding_model_form?).to be(false)
      end
    end
  end

  describe 'chunking strategy values' do
    let(:collection_record) do
      build(
        :ai_active_context_collection,
        :code_collection,
        metadata: {
          current_indexing_embedding_model: current_model,
          next_indexing_embedding_model: next_model
        },
        options: collection_record_options
      )
    end

    let(:collection_record_options) do
      {
        chunk_strategy: 'code_bytes',
        chunk_strategy_size: 1000
      }
    end

    describe '#chunk_strategy' do
      it 'returns the chunk_strategy from the collection record' do
        expect(presenter.chunk_strategy).to eq('code_bytes')
      end
    end

    describe '#chunk_strategy_size' do
      it 'returns the chunk_strategy_size from the collection record' do
        expect(presenter.chunk_strategy_size).to eq(1000)
      end
    end

    context 'when chunk strategy values are not set' do
      let(:collection_record_options) { {} }

      describe '#chunk_strategy' do
        it 'returns nil' do
          expect(presenter.chunk_strategy).to be_nil
        end
      end

      describe '#chunk_strategy_size' do
        it 'returns nil' do
          expect(presenter.chunk_strategy_size).to be_nil
        end
      end
    end
  end
end
