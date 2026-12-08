# frozen_string_literal: true

module Types
  module Wikis
    class WikiPageFormatEnum < BaseEnum
      graphql_name 'WikiPageFormat'
      description 'Markup format used for a wiki page.'

      value 'MARKDOWN',
        value: 'markdown',
        description: 'Markdown markup format.'

      value 'RDOC',
        value: 'rdoc',
        description: 'RDoc markup format.'

      value 'ASCIIDOC',
        value: 'asciidoc',
        description: 'AsciiDoc markup format.'

      value 'ORG',
        value: 'org',
        description: 'Org markup format.'
    end
  end
end
