/**
 * System default labels (migration 0012): an untitled activity, a numbered group, a guest or deleted
 * user. The marker columns (activities.title_kind / title_arg, groups.default_number,
 * users.display_name_kind) record that the label is the system's, so it renders in the viewer's
 * locale. The stored title / name / display_name keeps the Chinese canonical text: those columns are
 * NOT NULL and are still read raw by exports, notifications and the live channel. A NULL marker means
 * a user-chosen label (or a row from before 0012) and is shown exactly as stored, even when the text
 * happens to match a default.
 */
import { localized, type UiLocale } from './localeText';
import { POLICY } from './policy';

export type DefaultTitleKind = 'untitled' | 'untitled_peer' | 'quick';
export type DefaultDisplayNameKind = 'guest' | 'deleted';

const isTitleKind = (v: string | null | undefined): v is DefaultTitleKind => v === 'untitled' || v === 'untitled_peer' || v === 'quick';
const isDisplayNameKind = (v: string | null | undefined): v is DefaultDisplayNameKind => v === 'guest' || v === 'deleted';

/** The default activity title for `kind`; `arg` is the HH:MM stamp of a quick question. */
export function defaultTitleText(kind: DefaultTitleKind, arg: string | null | undefined, locale: UiLocale): string {
  if (kind === 'untitled_peer') return localized(locale, '未命名互評', 'Untitled peer review');
  if (kind === 'quick') return localized(locale, `快問快答 ${arg ?? ''}`.trimEnd(), `Quick question ${arg ?? ''}`.trimEnd());
  return localized(locale, '未命名題目', 'Untitled question');
}

/** An activity title as the viewer reads it: only a marked default is localized. */
export function renderActivityTitle(
  title: string,
  kind: string | null | undefined,
  arg: string | null | undefined,
  locale: UiLocale,
): string {
  return isTitleKind(kind) ? defaultTitleText(kind, arg, locale) : title;
}

/** The default group name for number `n`, numbered from 01 (GROUP_DEFAULT_NAME). */
export function defaultGroupNameText(n: number, locale: UiLocale = 'zh-TW'): string {
  const number = String(n).padStart(2, '0');
  return localized(locale, POLICY.GROUP_DEFAULT_NAME.replace('01', number), `Group ${number}`);
}

/** A group name as the viewer reads it: only a numbered default group is localized. */
export function renderGroupName(name: string, defaultNumber: number | null | undefined, locale: UiLocale): string {
  return defaultNumber == null ? name : defaultGroupNameText(defaultNumber, locale);
}

/**
 * A snapshotted group name (D-14) as the viewer reads it. The snapshot froze the name at open time, so
 * the live group's number only applies while its current name still is that snapshot's canonical
 * default; a group renamed since keeps the frozen name.
 */
export function renderSnapshotGroupName(
  snapshotName: string,
  defaultNumber: number | null | undefined,
  currentName: string | null | undefined,
  locale: UiLocale,
): string {
  if (defaultNumber == null || currentName !== snapshotName) return snapshotName;
  if (snapshotName !== defaultGroupNameText(defaultNumber, 'zh-TW')) return snapshotName;
  return defaultGroupNameText(defaultNumber, locale);
}

/** The placeholder display name for a guest with no nickname or a deleted account. */
export function defaultDisplayNameText(kind: DefaultDisplayNameKind, locale: UiLocale): string {
  return kind === 'guest' ? localized(locale, '訪客', 'Guest') : localized(locale, '已刪除的使用者', 'Deleted user');
}

/** A display name as the viewer reads it: only a marked placeholder is localized. */
export function renderDisplayName(name: string, kind: string | null | undefined, locale: UiLocale): string {
  return isDisplayNameKind(kind) ? defaultDisplayNameText(kind, locale) : name;
}
