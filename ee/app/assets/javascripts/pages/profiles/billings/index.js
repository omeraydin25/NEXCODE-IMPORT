import { defineAsyncComponent } from 'vue';
import { initSimpleApp } from '~/helpers/init_simple_app_helper';

// The pricing app is loaded only when its mount point is on the page. It is
// absent when the subscription service is unavailable.
initSimpleApp(
  '#js-pricing-information',
  defineAsyncComponent(
    () =>
      import(
        /* webpackChunkName: 'profileBillingPricingInformation' */ 'ee/billings/pricing_information/components/app.vue'
      ),
  ),
);
