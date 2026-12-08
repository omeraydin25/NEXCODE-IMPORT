import { EDIT_DASHBOARD_ROUTE_NAME, HOME_ROUTE_NAME, NEW_DASHBOARD_ROUTE_NAME } from './constants';
import DashboardBuilderPage from './pages/dashboard_builder.vue';
import HomePage from './pages/home.vue';

export const createRoutes = () => [
  { name: HOME_ROUTE_NAME, path: '/', component: HomePage },
  {
    name: NEW_DASHBOARD_ROUTE_NAME,
    path: '/dashboards/new',
    component: DashboardBuilderPage,
  },
  {
    name: EDIT_DASHBOARD_ROUTE_NAME,
    path: '/dashboards/:id/edit',
    component: DashboardBuilderPage,
    props: true,
  },
  { path: '*', redirect: '/' },
];
