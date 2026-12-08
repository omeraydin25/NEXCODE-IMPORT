import { SwaggerUIBundle } from 'swagger-ui-dist';
import { getParameterByName } from '~/lib/utils/url_utility';

const renderSwaggerUI = (spec) => {
  Promise.all([import(/* webpackChunkName: 'openapi' */ 'swagger-ui-dist/swagger-ui.css')])
    .then(() => {
      SwaggerUIBundle({
        spec,
        dom_id: '#swagger-ui',
        deepLinking: true,
        displayOperationId: Boolean(getParameterByName('displayOperationId')),
      });
    })
    .catch((error) => {
      throw error;
    });
};

const addInitHook = () => {
  window.addEventListener(
    'message',
    (event) => {
      if (event.origin !== window.location.origin) {
        return;
      }

      let message;

      try {
        message = JSON.parse(event.data);
      } catch (e) {
        return;
      }

      if (message.type !== 'swagger-init' || !message.spec) {
        return;
      }

      renderSwaggerUI(message.spec);
    },
    false,
  );
};

addInitHook();
export default {};
