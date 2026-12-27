import { beforeEach, describe, expect, it, vi } from 'vitest';
import { confirmAndPublishNotice, publishConfirmMessage, type NoticeDraft } from '../src/lib/siteNotice';

beforeEach(() => {
  document.body.innerHTML = '';
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
  };
});

describe('siteNotice publish confirmation', () => {
  it('states impact, type, Chinese text, English fallback, and withdrawal time', () => {
    const withoutEnOrEnd: NoticeDraft = {
      level: 'info',
      message_zh: '系統將於今晚維護',
      message_en: '',
      ends_at: null,
    };
    const msg1 = publishConfirmMessage(withoutEnOrEnd);
    expect(msg1).toContain('所有使用者將立即看到');
    expect(msg1).toContain('一般公告');
    expect(msg1).toContain('系統將於今晚維護');
    expect(msg1).toContain('顯示中文');
    expect(msg1).toContain('無');

    const withEnAndEnd: NoticeDraft = {
      level: 'warning',
      message_zh: '緊急維護中',
      message_en: 'Emergency maintenance',
      ends_at: new Date('2026-12-30T10:00:00Z').getTime(),
    };
    const msg2 = publishConfirmMessage(withEnAndEnd);
    expect(msg2).toContain('維護或服務異常');
    expect(msg2).toContain('緊急維護中');
    expect(msg2).toContain('Emergency maintenance');
    expect(msg2).not.toContain('無（不自動撤下）');
  });

  it('sends nothing when the user declines', async () => {
    const send = vi.fn();
    const pending = confirmAndPublishNotice(
      { level: 'info', message_zh: '測試公告', message_en: '', ends_at: null },
      send,
    );
    document.querySelector<HTMLButtonElement>('dialog button:not(.primary)')!.click();
    expect(await pending).toBeNull();
    expect(send).not.toHaveBeenCalled();
  });

  it('sends the draft when the user confirms', async () => {
    const draft: NoticeDraft = { level: 'warning', message_zh: '維護公告', message_en: 'Maintenance', ends_at: null };
    const send = vi.fn(async () => ({ ok: true }));
    const pending = confirmAndPublishNotice(draft, send);
    document.querySelector<HTMLButtonElement>('dialog button.primary')!.click();
    expect(await pending).toEqual({ ok: true });
    expect(send).toHaveBeenCalledWith(draft);
  });
});
