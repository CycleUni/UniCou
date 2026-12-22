/** Server-generated default text follows the viewer locale (0012 markers); Chinese output is unchanged. */
import { strToU8 } from 'fflate';
import { describe, expect, it } from 'vitest';
import { renderActivityTitle, renderDisplayName, renderGroupName, renderSnapshotGroupName } from '../../src/lib/defaultNames';
import { readQti } from '../../src/services/activities/qti/read';
import { hiddenExamTitle, studentTitle, untitledTitle, viewerTitle } from '../../src/services/activities/titles';
import { defaultGroupName } from '../../src/services/roster/groups';

describe('localized default titles', () => {
  it('keeps the Chinese defaults and adds English ones', () => {
    expect(untitledTitle('zh-TW')).toBe('未命名題目');
    expect(untitledTitle('en')).toBe('Untitled question');
    expect(hiddenExamTitle('zh-TW')).toBe('考試');
    expect(hiddenExamTitle('en')).toBe('Exam');
    expect(defaultGroupName(1)).toBe('第 01 組');
    expect(defaultGroupName(12, 'en')).toBe('Group 12');
  });

  it('renders the neutral exam title in the viewer locale and never translates a teacher title', () => {
    expect(studentTitle('exam', 'What is 2 + 2?', ['What is 2 + 2?'], 'en')).toBe('Exam');
    expect(studentTitle('exam', 'What is 2 + 2?', ['What is 2 + 2?'])).toBe('考試');
    expect(studentTitle('exam', '期中考', ['What is 2 + 2?'], 'en')).toBe('期中考');
  });
});

describe('marked default labels render in the viewer locale (0012)', () => {
  it('renders each marked default title for Chinese and English viewers', () => {
    expect(renderActivityTitle('未命名題目', 'untitled', null, 'zh-TW')).toBe('未命名題目');
    expect(renderActivityTitle('未命名題目', 'untitled', null, 'en')).toBe('Untitled question');
    expect(renderActivityTitle('未命名互評', 'untitled_peer', null, 'zh-TW')).toBe('未命名互評');
    expect(renderActivityTitle('未命名互評', 'untitled_peer', null, 'en')).toBe('Untitled peer review');
    expect(renderActivityTitle('快問快答 09:30', 'quick', '09:30', 'zh-TW')).toBe('快問快答 09:30');
    expect(renderActivityTitle('快問快答 09:30', 'quick', '09:30', 'en')).toBe('Quick question 09:30');
  });

  it('renders a numbered default group and placeholder names per viewer', () => {
    expect(renderGroupName('第 01 組', 1, 'zh-TW')).toBe('第 01 組');
    expect(renderGroupName('第 01 組', 1, 'en')).toBe('Group 01');
    expect(renderDisplayName('訪客', 'guest', 'zh-TW')).toBe('訪客');
    expect(renderDisplayName('訪客', 'guest', 'en')).toBe('Guest');
    expect(renderDisplayName('已刪除的使用者', 'deleted', 'zh-TW')).toBe('已刪除的使用者');
    expect(renderDisplayName('已刪除的使用者', 'deleted', 'en')).toBe('Deleted user');
  });

  it('keeps a snapshotted default group name frozen once the group is renamed', () => {
    expect(renderSnapshotGroupName('第 02 組', 2, '第 02 組', 'en')).toBe('Group 02');
    expect(renderSnapshotGroupName('第 02 組', 2, '夢幻隊', 'en')).toBe('第 02 組');
    expect(renderSnapshotGroupName('第 02 組', null, '第 02 組', 'en')).toBe('第 02 組');
  });

  it('never translates an unmarked label, including old rows and self-chosen defaults', () => {
    // Rows from before 0012 carry no marker: the stored string shows exactly as before.
    expect(renderActivityTitle('未命名題目', null, null, 'en')).toBe('未命名題目');
    expect(renderActivityTitle('Untitled question', null, null, 'zh-TW')).toBe('Untitled question');
    expect(renderGroupName('第 01 組', null, 'en')).toBe('第 01 組');
    expect(renderDisplayName('訪客', null, 'en')).toBe('訪客');
    expect(renderDisplayName('已刪除的使用者', null, 'en')).toBe('已刪除的使用者');
    // A teacher who typed the default text themselves keeps it in both locales.
    expect(viewerTitle('staff', { kind: 'question', title: '未命名題目', title_kind: null }, [], 'en')).toBe('未命名題目');
    expect(viewerTitle('student', { kind: 'peer', title: '未命名互評', title_kind: null }, [], 'en')).toBe('未命名互評');
  });

  it('shows a marked default to staff and students alike, ahead of the neutral exam title', () => {
    const row = { kind: 'exam', title: '未命名題目', title_kind: 'untitled', title_arg: null };
    expect(viewerTitle('staff', row, ['What is 2 + 2?'], 'en')).toBe('Untitled question');
    expect(viewerTitle('student', row, ['What is 2 + 2?'], 'en')).toBe('Untitled question');
    expect(viewerTitle('student', row, ['What is 2 + 2?'], 'zh-TW')).toBe('未命名題目');
  });
});

const TRUE_FALSE = `<?xml version="1.0" encoding="UTF-8"?>
<questestinterop>
  <item ident="i1" title="The earth is flat" xmlns:wm="http://www.sun.net.tw/WisdomMaster">
    <presentation><flow><material><mattext>The earth is flat.</mattext></material>
      <response_lid ident="RESPONSE" rcardinality="Single"><render_choice>
        <response_label ident="T"><flow_mat><material><mattext>Agree</mattext></material></flow_mat></response_label>
        <response_label ident="F"><flow_mat><material><mattext>Disagree</mattext></material></flow_mat></response_label>
      </render_choice></response_lid></flow></presentation>
    <resprocessing><outcomes><decvar vartype="Integer" defaultval="0"/></outcomes>
      <respcondition><conditionvar><varequal respident="RESPONSE">F</varequal></conditionvar>
        <setvar action="Set">1</setvar></respcondition></resprocessing>
    <wm:class><wm:version>5</wm:version><wm:volume>4</wm:volume><wm:chapter>3</wm:chapter><wm:paragraph>0</wm:paragraph><wm:section>0</wm:section></wm:class>
  </item>
</questestinterop>`;

describe('localized QTI 1.2 generated text', () => {
  it('keeps the Chinese folder and true/false labels by default', () => {
    const { questions } = readQti(strToU8(TRUE_FALSE));
    expect(questions[0]?.folder).toBe('分類 5-4-3');
    expect(questions[0]?.options.map((o) => o.label)).toEqual(['是', '否']);
  });

  it('generates them in English for an English importer', () => {
    const { questions } = readQti(strToU8(TRUE_FALSE), 'en');
    expect(questions[0]?.folder).toBe('Category 5-4-3');
    expect(questions[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['True', false],
      ['False', true],
    ]);
  });
});
