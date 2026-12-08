# frozen_string_literal: true

module Gitlab
  module Geo
    # Builds the links for a model record: the page of the resource that owns it, the documentation of its
    # feature and the Geo troubleshooting documentation. Links that don't apply to the record are left out.
    class ModelLinks
      # @param model [ApplicationRecord] a record of a model listed by {Gitlab::Geo::ModelMapper}
      def initialize(model)
        @model = model
      end

      # @return [Array<Hash>] the links, each with :type, :text and :link keys
      def links
        [view_model_link, model_docs_link, troubleshooting_link].compact
      end

      private

      attr_reader :model

      # @note Errors are reported and the link is left out, so building the links never raises.
      def view_model_link
        case model
        when ::Project
          build_link('view_model', s_('Geo|View project'), url_helpers.admin_project_url(model))
        end
      rescue StandardError, NotImplementedError => e
        Gitlab::ErrorTracking.track_exception(e, model_class: model.class.name, model_id: model.id)
        nil
      end

      def model_docs_link
        case model
        when ::Project
          build_link('model_docs', s_('Geo|Projects documentation'),
            url_helpers.help_page_url('user/project/_index.md'))
        end
      end

      def troubleshooting_link
        return unless ::Gitlab::Geo.enabled?

        build_link('troubleshooting', s_('Geo|View troubleshooting docs'),
          url_helpers.help_page_url('administration/geo/replication/troubleshooting/common.md'))
      end

      def build_link(type, text, link)
        { type: type, text: text, link: link }
      end

      def url_helpers
        Gitlab::Routing.url_helpers
      end
    end
  end
end
