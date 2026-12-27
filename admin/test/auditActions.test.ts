import { describe, expect, it } from 'vitest';
import { AUDIT_ACTIONS, AUDIT_TARGET_TYPES, actionLabel, targetTypeLabel } from '../src/lib/auditActions';

describe('auditActions', () => {
  it('maps known action codes to human-readable labels', () => {
    expect(actionLabel('admin.user_update')).not.toBe('admin.user_update');
    expect(actionLabel('site_notice.publish')).not.toBe('site_notice.publish');
    expect(actionLabel('exam.grade')).not.toBe('exam.grade');
  });

  it('falls back to the raw code for unknown actions and target types', () => {
    expect(actionLabel('future.unknown_action')).toBe('future.unknown_action');
    expect(targetTypeLabel('future_target_type')).toBe('future_target_type');
  });

  it('resolves every configured action and target type to a non-empty string', () => {
    for (const code of Object.keys(AUDIT_ACTIONS)) {
      expect(actionLabel(code).trim().length).toBeGreaterThan(0);
    }
    for (const type of Object.keys(AUDIT_TARGET_TYPES)) {
      expect(targetTypeLabel(type).trim().length).toBeGreaterThan(0);
    }
    expect(targetTypeLabel('course')).not.toBe('course');
  });
});
