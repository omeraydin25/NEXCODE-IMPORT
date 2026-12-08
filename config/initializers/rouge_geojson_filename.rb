# frozen_string_literal: true

# Rouge's JSON lexer does not list GeoJSON, so `*.geojson` blobs are guessed as plaintext and shown uncoloured.
Rouge::Lexers::JSON.filenames('*.geojson')
