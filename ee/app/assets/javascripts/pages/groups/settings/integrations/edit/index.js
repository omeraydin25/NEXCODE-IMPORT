import '~/pages/groups/settings/integrations/edit/index';
import { initWorkforceSyncDefects } from 'ee/integrations/workforce_sync_defects';
import { initWorkforceSyncStatus } from 'ee/integrations/workforce_sync_status';

initWorkforceSyncStatus();
initWorkforceSyncDefects();
