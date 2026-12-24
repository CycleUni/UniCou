/**
 * QTI export (P1-3, SDD §22.56.2): the course's questions as a QTI 3.0 content package, one item file per question,
 * pictures under media/. What QTI export does not cover is listed in export-report.txt inside the zip, never just
 * dropped. The zip is streamed: one picture is in memory at a time.
 */
import { and, asc, eq, isNull, ne } from 'drizzle-orm';
import { Zip, ZipDeflate, ZipPassThrough, strToU8 } from 'fflate';
import { activities, activityItems, createDb, files, itemOptions, runBatch } from '../../../db';
import { itemType } from '../../../db/itemType';
import { textKeyAnswers } from '../../../durable-objects/live/policies/exam';
import { isNewItemType } from '../../../durable-objects/live/policies/questionTypes';
import type { Env } from '../../../env';
import { AppError } from '../../../lib/errors';
import { localized, type UiLocale } from '../../../lib/localeText';
import { POLICY } from '../../../lib/policy';
import { inList } from '../../../lib/sql';
import { escapeXml } from '../../../lib/xml';
import { localeOf } from '../../accounts/users';
import { audit, type RequestMeta } from '../../admin/audit';

export interface ExportedItem {
  id: string;
  type: 'single' | 'multi' | 'text';
  prompt: string;
  /** Path of the picture inside the package. */
  image: string | null;
  /** Accepted answers of a text question that has them. */
  answers: string[];
  options: { label: string; is_correct: boolean; image: string | null }[];
}

/** Plain text → XHTML that reads back the same: line breaks as `<br/>`, indented text (code) as `<pre>`. */
function inline(text: string): string {
  if (/(^|\n)[ \t]| {2}|\t/.test(text)) return `<pre>${escapeXml(text)}</pre>`;
  return text.split('\n').map(escapeXml).join('<br/>');
}
const block = (text: string) => {
  const x = inline(text);
  return x.startsWith('<pre>') ? x : `<p>${x}</p>`;
};
const img = (path: string) => `<img src="../${escapeXml(path)}" alt=""/>`;

export function itemXml(item: ExportedItem): string {
  const choice = item.type !== 'text';
  const keys = item.options.flatMap((o, i) => (o.is_correct ? [`C${i + 1}`] : []));
  const values = choice ? keys : item.answers.slice(0, 1);
  const correct =
    values.length === 0
      ? ''
      : `<qti-correct-response>${values.map((v) => `<qti-value>${escapeXml(v)}</qti-value>`).join('')}</qti-correct-response>`;
  // Several accepted spellings of a short answer are a mapping, each worth full marks.
  const mapping =
    !choice && item.answers.length > 1
      ? `<qti-mapping default-value="0">${item.answers
          .map((a) => `<qti-map-entry map-key="${escapeXml(a)}" mapped-value="1" case-sensitive="false"/>`)
          .join('')}</qti-mapping>`
      : '';
  const cardinality = item.type === 'multi' ? 'multiple' : 'single';
  const interaction = choice
    ? `<qti-choice-interaction response-identifier="RESPONSE" max-choices="${item.type === 'single' ? 1 : 0}">
${item.options
  .map(
    (o, i) =>
      `      <qti-simple-choice identifier="C${i + 1}">${o.image === null ? '' : img(o.image)}${inline(o.label)}</qti-simple-choice>`,
  )
  .join('\n')}
    </qti-choice-interaction>`
    : item.answers.length > 0
      ? '<div><qti-text-entry-interaction response-identifier="RESPONSE"/></div>'
      : '<qti-extended-text-interaction response-identifier="RESPONSE"/>';
  const title = Array.from(item.prompt.replace(/\s+/g, ' ').trim()).slice(0, 80).join('');
  const processing =
    values.length === 0
      ? ''
      : `\n  <qti-response-processing template="https://purl.imsglobal.org/spec/qti/v3p0/rptemplates/${
          mapping === '' ? 'match_correct' : 'map_response'
        }.xml"/>`;
  return `<?xml version="1.0" encoding="UTF-8"?>
<qti-assessment-item xmlns="http://www.imsglobal.org/xsd/imsqtiasi_v3p0" identifier="i-${item.id}" title="${escapeXml(title)}" adaptive="false" time-dependent="false">
  <qti-response-declaration identifier="RESPONSE" cardinality="${cardinality}" base-type="${choice ? 'identifier' : 'string'}">${correct}${mapping}</qti-response-declaration>
  <qti-outcome-declaration identifier="SCORE" cardinality="single" base-type="float"/>
  <qti-item-body>
    ${block(item.prompt)}
    ${item.image === null ? '' : `<p>${img(item.image)}</p>`}
    ${interaction}
  </qti-item-body>${processing}
</qti-assessment-item>
`;
}

export function manifestXml(courseId: string, items: readonly ExportedItem[]): string {
  const resources = items.map((i) => {
    const href = `items/${i.id}.xml`;
    const media = [i.image, ...i.options.map((o) => o.image)].filter((p): p is string => p !== null);
    return `    <resource identifier="r-${i.id}" type="imsqti_item_xmlv3p0" href="${href}">
${[href, ...new Set(media)].map((f) => `      <file href="${escapeXml(f)}"/>`).join('\n')}
    </resource>`;
  });
  return `<?xml version="1.0" encoding="UTF-8"?>
<manifest xmlns="http://www.imsglobal.org/xsd/qti/qtiv3p0/imscp_v1p1" identifier="unicou-${courseId}">
  <metadata><schema>QTI Package</schema><schemaversion>3.0.0</schemaversion></metadata>
  <organizations/>
  <resources>
${resources.join('\n')}
  </resources>
</manifest>
`;
}

const EXT: Record<string, string> = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/heic': 'heic' };

/**
 * Skip reasons stay bilingual in the report (it may be read in another system): the operator's locale only
 * decides which language comes first, so the Chinese report is unchanged and no information is dropped.
 */
const SKIP_REASONS = {
  image: ['要學生上傳圖片作答 / image answer', 'image answer / 要學生上傳圖片作答'],
  hotspot: ['圖片熱點題 / image hotspot', 'image hotspot / 圖片熱點題'],
  numeric: ['參數化數值題 / parametric numeric', 'parametric numeric / 參數化數值題'],
  ordering: ['排序題 / ordering', 'ordering / 排序題'],
  empty: ['沒有題目文字 / no question text', 'no question text / 沒有題目文字'],
} as const;

const skipReason = (locale: UiLocale, reason: keyof typeof SKIP_REASONS): string =>
  localized(locale, SKIP_REASONS[reason][0], SKIP_REASONS[reason][1]);

export async function exportQti(
  env: Env,
  courseId: string,
  actorId: string,
  folderId: string | undefined,
  meta: RequestMeta,
): Promise<{ body: ReadableStream<Uint8Array>; skipped: number; count: number }> {
  const db = createDb(env.UNICOU_DB);
  const locale = await localeOf(env, actorId);
  const inBank = and(
    eq(activities.courseId, courseId),
    isNull(activities.deletedAt),
    ne(activities.kind, 'peer'),
    ...(folderId === undefined ? [] : [eq(activities.folderId, folderId)]),
  );
  const [rows, options] = await runBatch(db, [
    db
      .select({
        id: activityItems.id,
        kind: activities.kind,
        type: itemType,
        prompt: activityItems.prompt,
        require_image: activityItems.requireImage,
        allow_other: activityItems.allowOther,
        media_file_id: activityItems.mediaFileId,
        correct_text: activityItems.correctText,
      })
      .from(activityItems)
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inBank)
      .orderBy(asc(activities.createdAt), asc(activities.id), asc(activityItems.sort))
      .limit(POLICY.QTI_EXPORT_ITEMS_MAX + 1),
    db
      .select({
        item_id: itemOptions.itemId,
        label: itemOptions.label,
        is_correct: itemOptions.isCorrect,
        media_file_id: itemOptions.mediaFileId,
      })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inBank)
      .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
  ]);
  if (rows.length > POLICY.QTI_EXPORT_ITEMS_MAX)
    throw new AppError('qimport.errExportTooLarge', { extra: { max: POLICY.QTI_EXPORT_ITEMS_MAX } });
  const byItem = new Map<string, typeof options>();
  for (const o of options) byItem.set(o.item_id, [...(byItem.get(o.item_id) ?? []), o]);

  const skipped: string[] = [];
  const kept = rows.filter((r) => {
    const reason = isNewItemType(r.type)
      ? r.type
      : r.type === 'image' || r.require_image
        ? 'image'
        : r.prompt.trim() === ''
          ? 'empty'
          : null;
    if (reason !== null)
      skipped.push(`- ${Array.from(r.prompt.replace(/\s+/g, ' ')).slice(0, 60).join('') || r.id}: ${skipReason(locale, reason)}`);
    return reason === null;
  });
  if (kept.length === 0) throw new AppError('qimport.errNothingToExport', { extra: { skipped: skipped.length } });

  const wanted = [
    ...new Set(
      kept
        .flatMap((r) => [r.media_file_id, ...(byItem.get(r.id) ?? []).map((o) => o.media_file_id)])
        .filter((x): x is string => x !== null),
    ),
  ];
  const pictures =
    wanted.length === 0
      ? []
      : await db
          .select({ id: files.id, r2_key: files.r2Key, content_type: files.contentType, size: files.sizeBytes })
          .from(files)
          .where(and(inList(files.id, wanted), eq(files.courseId, courseId), eq(files.status, 'committed')));
  if (pictures.length > POLICY.QTI_EXPORT_IMAGES_MAX || pictures.reduce((n, p) => n + p.size, 0) > POLICY.QTI_EXPORT_BYTES_MAX)
    throw new AppError('qimport.errExportTooLarge', { extra: { max_bytes: POLICY.QTI_EXPORT_BYTES_MAX } });

  await audit(env, {
    actorId,
    courseId,
    action: 'activity.export_qti',
    targetType: 'course',
    targetId: courseId,
    details: { count: kept.length, skipped: skipped.length, files: pictures.length },
    ...meta,
  });

  async function* parts(): AsyncGenerator<Uint8Array> {
    const out: Uint8Array[] = [];
    const zip = new Zip((err, chunk) => {
      if (err) throw err;
      out.push(chunk);
    });
    const text = (name: string, body: string) => {
      const f = new ZipDeflate(name);
      zip.add(f);
      f.push(strToU8(body), true);
    };
    const paths = new Map<string, string>();
    let missing = 0;
    for (const p of pictures) {
      const obj = await env.UNICOU_R2_FILES.get(p.r2_key);
      if (obj === null) continue;
      const path = `media/${p.id}.${EXT[p.content_type] ?? 'bin'}`;
      // Pictures are already compressed: stored as they are.
      const f = new ZipPassThrough(path);
      zip.add(f);
      f.push(new Uint8Array(await obj.arrayBuffer()), true);
      paths.set(p.id, path);
      yield* out.splice(0);
    }
    const pathOf = (id: string | null) => {
      if (id === null) return null;
      const path = paths.get(id) ?? null;
      if (path === null) missing++;
      return path;
    };
    const items: ExportedItem[] = kept.map((r) => {
      const choice = r.type === 'single' || r.type === 'multi';
      return {
        id: r.id,
        type: choice ? (r.type as 'single' | 'multi') : 'text',
        prompt: r.prompt,
        image: pathOf(r.media_file_id),
        answers: choice ? [] : textKeyAnswers(r.correct_text),
        options: choice
          ? (byItem.get(r.id) ?? []).map((o) => ({ label: o.label, is_correct: o.is_correct, image: pathOf(o.media_file_id) }))
          : [],
      };
    });
    for (const item of items) {
      text(`items/${item.id}.xml`, itemXml(item));
      yield* out.splice(0);
    }
    text('imsmanifest.xml', manifestXml(courseId, items));
    const other = kept.filter((r) => r.allow_other).length;
    text(
      'export-report.txt',
      localized(
        locale,
        [
          `匯出題數 / questions exported: ${items.length}`,
          `未匯出 / not exported: ${skipped.length}`,
          ...skipped,
          ...(missing > 0 ? [`找不到的圖片 / missing pictures: ${missing}`] : []),
          ...(other > 0 ? [`「其他」自由填答選項未匯出的題數 / questions whose "Other" choice was left out: ${other}`] : []),
          '',
          '不包含：章節、標籤、迷思概念標籤、詳解檔案、配分與活動設定。',
          'Not included: chapters, tags, misconception labels, explanation files, points and activity settings.',
          '',
        ],
        [
          `questions exported / 匯出題數: ${items.length}`,
          `not exported / 未匯出: ${skipped.length}`,
          ...skipped,
          ...(missing > 0 ? [`missing pictures / 找不到的圖片: ${missing}`] : []),
          ...(other > 0 ? [`questions whose "Other" choice was left out / 「其他」自由填答選項未匯出的題數: ${other}`] : []),
          '',
          'Not included: chapters, tags, misconception labels, explanation files, points and activity settings.',
          '不包含：章節、標籤、迷思概念標籤、詳解檔案、配分與活動設定。',
          '',
        ],
      ).join('\r\n'),
    );
    zip.end();
    yield* out.splice(0);
  }

  const it = parts();
  const body = new ReadableStream<Uint8Array>({
    async pull(controller) {
      const next = await it.next();
      if (next.done) controller.close();
      else controller.enqueue(next.value);
    },
    async cancel() {
      await it.return(undefined);
    },
  });
  return { body, skipped: skipped.length, count: kept.length };
}
