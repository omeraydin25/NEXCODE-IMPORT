# frozen_string_literal: true

module Gitlab
  module Config
    module Loader
      class MultiDocYaml
        include Gitlab::Utils::StrongMemoize

        MULTI_DOC_DIVIDER = /^---\s+/

        def initialize(
          config, max_documents:, additional_permitted_classes: [], allowed_leading_directives: [],
          reject_empty: false, filename: nil)
          @config = config
          @max_documents = max_documents
          @additional_permitted_classes = additional_permitted_classes
          @allowed_leading_directives = allowed_leading_directives
          @reject_empty = reject_empty
          @filename = filename
        end

        def valid?
          documents.all?(&:valid?)
        end

        def load_raw!
          documents.map(&:load_raw!)
        end

        def load!
          documents.map(&:load!)
        end

        private

        attr_reader :config, :max_documents, :additional_permitted_classes, :allowed_leading_directives,
          :reject_empty, :filename

        # Valid YAML files can start with either a leading delimiter or no delimiter.
        # To avoid counting a leading delimiter towards the document limit,
        # this method splits the file by one more than the maximum number of permitted documents.
        # It then discards the first document if it is blank.
        def documents
          raw_docs = config.split(MULTI_DOC_DIVIDER, max_documents_including_leading_delimiter)
          docs = join_leading_directives(raw_docs).map do |d|
            Yaml.new(d, additional_permitted_classes: additional_permitted_classes,
              filename: filename)
          end

          docs.shift if docs.first.blank?
          docs.reject!(&:blank?) if reject_empty
          docs
        end
        strong_memoize_attr :documents

        # Directives like `%YAML 1.1` must be followed by `---` in the same document,
        # so join a leading part that has only allowed directives with the next document.
        def join_leading_directives(raw_docs)
          return raw_docs unless raw_docs.size > 1 && allowed_directives_only?(raw_docs.first)

          ["#{raw_docs.first}---\n#{raw_docs[1]}", *raw_docs.drop(2)]
        end

        def allowed_directives_only?(raw_doc)
          return false if allowed_leading_directives.empty?
          return false if raw_doc.bytesize > Gitlab::CurrentSettings.current_application_settings.max_yaml_size_bytes

          raw_doc = Gitlab::EncodingHelper.strip_bom(raw_doc) if Gitlab::EncodingHelper.valid_utf8?(raw_doc)

          found_directive = false
          all_allowed = raw_doc.each_line.all? do |line|
            line = line.strip
            next true if line.empty? || line.start_with?('#')

            found_directive = true
            allowed_leading_directives.include?(line)
          end

          found_directive && all_allowed
        end

        def max_documents_including_leading_delimiter
          max_documents + 1
        end
      end
    end
  end
end
