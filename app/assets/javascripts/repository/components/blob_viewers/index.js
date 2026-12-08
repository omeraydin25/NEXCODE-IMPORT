import { defineAsyncComponent } from 'vue';

export const viewers = {
  csv: defineAsyncComponent(() => import('./csv_viewer.vue')),
  download: defineAsyncComponent(
    () => import('jh_else_ce/repository/components/blob_viewers/download_viewer.vue'),
  ),
  image: defineAsyncComponent(() => import('./image_viewer.vue')),
  video: defineAsyncComponent(() => import('./video_viewer.vue')),
  empty: defineAsyncComponent(() => import('./empty_viewer.vue')),
  text: defineAsyncComponent(() => import('~/blob/components/source_viewer/source_viewer.vue')),
  pdf: defineAsyncComponent(
    () => import('jh_else_ce/repository/components/blob_viewers/pdf_viewer.vue'),
  ),
  lfs: defineAsyncComponent(
    () => import('jh_else_ce/repository/components/blob_viewers/lfs_viewer.vue'),
  ),
  audio: defineAsyncComponent(() => import('./audio_viewer.vue')),
  svg: defineAsyncComponent(() => import('./image_viewer.vue')),
  sketch: defineAsyncComponent(() => import('./sketch_viewer.vue')),
  notebook: defineAsyncComponent(() => import('./notebook_viewer.vue')),
  openapi: defineAsyncComponent(() => import('./openapi_viewer.vue')),
  geo_json: defineAsyncComponent(() => import('./geo_json/geo_json_viewer.vue')),
  too_large: defineAsyncComponent(() => import('./too_large_viewer.vue')),
};

export const loadViewer = (type, isUsingLfs, isTooLarge) => {
  let viewer = viewers[type];

  if (isTooLarge) {
    viewer = viewers.too_large;
  } else if (!viewer && isUsingLfs) {
    viewer = viewers.lfs;
  }

  return viewer;
};
