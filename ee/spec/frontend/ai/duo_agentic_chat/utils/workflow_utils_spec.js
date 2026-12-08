import { WorkflowUtils } from 'ee/ai/duo_agentic_chat/utils/workflow_utils';
import {
  MOCK_PARSE_WORKFLOW_RESPONSE,
  MOCK_PARSE_WORKFLOW_EMPTY_RESPONSE,
  MOCK_PARSE_WORKFLOW_WITH_CHECKPOINT_RESPONSE,
} from './mock_data';

describe('WorkflowUtils', () => {
  describe('parseWorkflowData', () => {
    it('returns null when there are no workflow nodes', () => {
      const result = WorkflowUtils.parseWorkflowData(MOCK_PARSE_WORKFLOW_EMPTY_RESPONSE);

      expect(result).toBeNull();
    });

    it('returns the latestCheckpoint from the first workflow node', () => {
      const result = WorkflowUtils.parseWorkflowData(MOCK_PARSE_WORKFLOW_RESPONSE);

      expect(result.workflowGoal).toBe('Test goal');
      expect(result.workflowStatus).toBe('RUNNING');
      expect(result.duoMessages).toHaveLength(1);
    });

    it('returns null when the workflow has no latestCheckpoint', () => {
      const result = WorkflowUtils.parseWorkflowData(MOCK_PARSE_WORKFLOW_WITH_CHECKPOINT_RESPONSE);

      expect(result).toBeNull();
    });
  });

  describe('parseWorkflowStatus', () => {
    it('returns null when there are no workflow nodes', () => {
      expect(WorkflowUtils.parseWorkflowStatus(MOCK_PARSE_WORKFLOW_EMPTY_RESPONSE)).toBeNull();
    });

    it('returns null for an empty response object', () => {
      expect(WorkflowUtils.parseWorkflowStatus({})).toBeNull();
    });

    it('returns the status of the first workflow node', () => {
      expect(WorkflowUtils.parseWorkflowStatus(MOCK_PARSE_WORKFLOW_RESPONSE)).toBe('RUNNING');
    });

    it('returns the status even when the workflow has no latestCheckpoint', () => {
      expect(WorkflowUtils.parseWorkflowStatus(MOCK_PARSE_WORKFLOW_WITH_CHECKPOINT_RESPONSE)).toBe(
        'CREATED',
      );
    });
  });

  describe('findParentTs', () => {
    const messages = [
      { message_id: 'msg-1', parent_ts: 'ts-0' },
      { message_id: 'msg-2', parent_ts: null },
    ];

    it('returns the parent_ts of the matching message', () => {
      expect(WorkflowUtils.findParentTs(messages, 'msg-1')).toBe('ts-0');
    });

    it('returns null when the matching message has no parent_ts', () => {
      expect(WorkflowUtils.findParentTs(messages, 'msg-2')).toBeNull();
    });

    it('returns null when no message matches', () => {
      expect(WorkflowUtils.findParentTs(messages, 'msg-3')).toBeNull();
    });

    it('returns null when no message ID is given', () => {
      expect(WorkflowUtils.findParentTs(messages, undefined)).toBeNull();
    });
  });

  describe('reconcileLoadedMessages', () => {
    const msg = (id) => ({ message_id: id, content: id });

    it('keeps the freshly streamed tail when the snapshot continues the checkpoint', () => {
      const loaded = [msg('m1'), msg('m2')];
      const pending = [msg('m1'), msg('m2'), msg('m3')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, pending)).toEqual([
        msg('m1'),
        msg('m2'),
        msg('m3'),
      ]);
    });

    it('keeps the tail when the snapshot is a truncated window of a longer thread', () => {
      const loaded = [msg('m1'), msg('m2'), msg('m3'), msg('m4'), msg('m5')];
      const pending = [msg('m4'), msg('m5'), msg('m6')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, pending)).toEqual([
        msg('m1'),
        msg('m2'),
        msg('m3'),
        msg('m4'),
        msg('m5'),
        msg('m6'),
      ]);
    });

    it('returns the loaded messages when the checkpoint already has the tail', () => {
      const loaded = [msg('m1'), msg('m2'), msg('m3')];
      const pending = [msg('m1'), msg('m2'), msg('m3')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, pending)).toEqual(loaded);
    });

    it('trusts the checkpoint when the last message diverges, e.g. a regenerated turn', () => {
      const loaded = [msg('m1'), msg('m2b')];
      const pending = [msg('m1'), msg('m2a'), msg('m3')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, pending)).toEqual(loaded);
    });

    it('returns the loaded messages when there is no snapshot', () => {
      const loaded = [msg('m1')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, [])).toEqual(loaded);
      expect(WorkflowUtils.reconcileLoadedMessages(loaded)).toEqual(loaded);
    });

    it('trusts the checkpoint when its last message lacks a message_id', () => {
      const loaded = [msg('m1'), { content: 'no id' }];
      const pending = [msg('m1'), { content: 'no id' }, msg('m3')];

      expect(WorkflowUtils.reconcileLoadedMessages(loaded, pending)).toEqual(loaded);
    });

    it('keeps the whole snapshot when the checkpoint has no messages yet', () => {
      const pending = [msg('m1'), msg('m2')];

      expect(WorkflowUtils.reconcileLoadedMessages([], pending)).toEqual(pending);
    });
  });
});
