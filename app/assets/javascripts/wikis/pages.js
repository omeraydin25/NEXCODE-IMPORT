import { mountWikiSidebar } from './mount_sidebar';
import { mountWikiPages } from './mount_pages';

export const mountApplications = () => {
  mountWikiSidebar();
  mountWikiPages();
};
