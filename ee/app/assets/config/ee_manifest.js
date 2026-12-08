// Sprockets 4 manifest for EE-only assets. config/application.rb registers it
// for each Gitlab.extensions entry whose app/assets/config dir exists (EE here,
// JH via jh_manifest.js), since the shared manifest cannot reference ee/ paths.
//= link_tree ../images
