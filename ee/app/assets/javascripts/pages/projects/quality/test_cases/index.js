import initTestCaseList from 'ee/test_case_list/test_case_list_bundle';
import { initWorkItemsRoot } from '~/work_items';
import { WORK_ITEM_TYPE_NAME_TEST_CASE } from '~/work_items/constants';

initTestCaseList({
  mountPointSelector: '#js-test-cases-list',
});
initWorkItemsRoot({ workItemType: WORK_ITEM_TYPE_NAME_TEST_CASE });
