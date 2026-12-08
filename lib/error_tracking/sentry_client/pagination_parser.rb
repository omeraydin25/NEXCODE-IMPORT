# frozen_string_literal: true

module ErrorTracking
  class SentryClient
    module PaginationParser
      PATTERN = /rel="(?<direction>\w+)";\sresults="(?<results>\w+)";\scursor="(?<cursor>.+)"/

      MAX_LINK_HEADER_BYTES = 8.kilobytes

      def self.parse(headers)
        link_header = headers['link'].to_s
        return {} if link_header.bytesize > MAX_LINK_HEADER_BYTES

        links = link_header.split(',')

        links.map { |link| parse_link(link) }.compact.to_h
      end

      def self.parse_link(link)
        match = link.match(PATTERN)

        return unless match
        return if match['results'] != "true"

        [match['direction'], { 'cursor' => match['cursor'] }]
      end
      private_class_method :parse_link
    end
  end
end
