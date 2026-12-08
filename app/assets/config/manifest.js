// Required by Sprockets 4. Declares the loose/wildcard assets that Sprockets 4
// no longer expands from config.assets.precompile globs; plain logical-path
// entries stay in config/application.rb. EE/JH ship their own manifests
// (ee_manifest.js, jh_manifest.js), registered per edition in application.rb.

// Loose FOSS images (png/svg/gif/jpg) under app/assets/images.
//= link_tree ../images

// Illustration SVGs shipped by the @gitlab/svgs package.
//= link_tree ../../../node_modules/@gitlab/svgs/dist/illustrations

// Per-locale JS compiled by `gettext:compile` into locale/<lang>/app.js before
// precompile runs. Sprockets 4 no longer expands the `locale/**/app.js` glob.
//= link_tree ../javascripts/locale .js
