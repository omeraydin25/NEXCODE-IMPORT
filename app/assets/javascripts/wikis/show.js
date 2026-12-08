import { mountWikiSidebar } from './mount_sidebar';
import { mountWikiApp } from './mount_content';

export const mountApplications = () => {
  mountWikiApp();
  mountWikiSidebar();
};
