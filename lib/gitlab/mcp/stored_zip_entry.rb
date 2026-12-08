# frozen_string_literal: true

module Gitlab
  module Mcp
    class StoredZipEntry
      def self.open(io, entry)
        io.seek(entry.local_header_offset)
        raise ::Zip::Error, "No local header for #{entry.name}" unless ::Zip::Entry.read_local_entry(io)

        new(io, entry.size)
      end

      def initialize(io, size)
        @io = io
        @start = io.tell
        @size = size
      end

      def pos
        @io.tell - @start
      end

      def read(length)
        length = [length, @size - pos].min
        @io.read(length) if length > 0
      end

      def skip(count)
        @io.seek([count, @size - pos].min, IO::SEEK_CUR)
      end
    end
  end
end
