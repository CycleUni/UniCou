/** iCalendar writer (C-FBK-03, SDD §22.29): escaping, folding, weekly RRULE in Asia/Taipei, instants in UTC. */
import { describe, expect, it } from 'vitest';
import { buildCalendar, escapeText, firstLocalDate, foldLine, utcStamp } from '../../src/services/calendar/ics';
import { currentTerm } from '../../src/services/calendar/feed';

// 2026-09-02 10:00 Asia/Taipei (a Wednesday), inside the first semester of the 115 academic year.
const AT = Date.UTC(2026, 8, 2, 2, 0, 0);

describe('ics', () => {
  it('escapes text and folds long lines at 75 octets without splitting characters', () => {
    expect(escapeText('a,b;c\\d\ne')).toBe('a\\,b\\;c\\\\d\\ne');
    const long = `SUMMARY:${'微積分'.repeat(20)}`;
    const folded = foldLine(long);
    const parts = folded.split('\r\n');
    expect(parts.length).toBeGreaterThan(1);
    for (const [i, p] of parts.entries()) {
      expect(new TextEncoder().encode(p).length).toBeLessThanOrEqual(75);
      if (i > 0) expect(p.startsWith(' ')).toBe(true);
    }
    expect(parts.map((p, i) => (i === 0 ? p : p.slice(1))).join('')).toBe(long);
    expect(foldLine('SHORT:x')).toBe('SHORT:x');
  });

  it('terms run August–February and February–August, Asia/Taipei', () => {
    const t = currentTerm(AT);
    expect(utcStamp(t.start)).toBe('20260731T160000Z'); // 2026-08-01 00:00 +08:00
    expect(utcStamp(t.end)).toBe('20270131T160000Z'); // 2027-02-01 00:00 +08:00
    // January still belongs to the first semester.
    expect(currentTerm(Date.UTC(2027, 0, 20)).start).toBe(t.start);
    expect(utcStamp(currentTerm(Date.UTC(2027, 2, 1)).start)).toBe('20270131T160000Z');
  });

  it('first local date of a weekday from the term start', () => {
    const { start } = currentTerm(AT); // 2026-08-01 is a Saturday
    expect(firstLocalDate(start, 6)).toBe('20260801');
    expect(firstLocalDate(start, 0)).toBe('20260802');
    expect(firstLocalDate(start, 1)).toBe('20260803');
    expect(firstLocalDate(start, 5)).toBe('20260807');
  });

  it('builds a calendar with weekly classes and due dates', () => {
    const term = currentTerm(AT);
    const body = buildCalendar({
      name: 'UniCou 課表',
      stamp: AT,
      term,
      events: [
        {
          kind: 'weekly',
          uid: 'meeting-1@unicou',
          summary: '微積分, 甲',
          weekday: 1,
          start_time: '08:10',
          end_time: '10:00',
          location: 'E301',
        },
        { kind: 'weekly', uid: 'bad@unicou', summary: 'no times', weekday: 2, start_time: '', end_time: '' },
        { kind: 'instant', uid: 'assignment-1@unicou', summary: '作業截止：HW1', at: Date.UTC(2026, 8, 10, 15, 59), description: '微積分' },
      ],
    });
    expect(body.endsWith('\r\n')).toBe(true);
    expect(body.split('\r\n').every((l) => !l.includes('\n'))).toBe(true);
    expect(body).toContain('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n');
    expect(body).toContain('X-WR-TIMEZONE:Asia/Taipei');
    expect(body).toContain('TZID:Asia/Taipei\r\nBEGIN:STANDARD');
    expect(body).toContain('SUMMARY:微積分\\, 甲');
    expect(body).toContain('DTSTART;TZID=Asia/Taipei:20260803T081000');
    expect(body).toContain('DTEND;TZID=Asia/Taipei:20260803T100000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270131T155959Z');
    expect(body).toContain('LOCATION:E301');
    expect(body).toContain('DTSTART:20260910T155900Z');
    expect(body).not.toContain('bad@unicou');
    expect((body.match(/BEGIN:VEVENT/g) ?? []).length).toBe(2);
    expect(body).toContain(`DTSTAMP:${utcStamp(AT)}`);
  });

  it('emits no extra VTIMEZONE when only Asia/Taipei (or an unknown zone) is used', () => {
    const term = currentTerm(AT);
    const body = buildCalendar({
      name: 'UniCou 課表',
      stamp: AT,
      term,
      events: [
        { kind: 'weekly', uid: 'tw@unicou', summary: '微積分', weekday: 1, start_time: '08:10', end_time: '10:00' },
        { kind: 'weekly', uid: 'unk@unicou', summary: 'Unknown', weekday: 2, start_time: '10:10', end_time: '12:00', tz: 'Mars/Olympus' },
      ],
    });
    expect((body.match(/BEGIN:VTIMEZONE/g) ?? []).length).toBe(1);
    expect(body).toContain('DTSTART;TZID=Asia/Taipei:20260804T101000');
  });

  it('writes a Tokyo event with Asia/Tokyo TZID and emits its VTIMEZONE once after Asia/Taipei', () => {
    const term = { start: Date.UTC(2026, 8, 1, -9, 0, 0), end: Date.UTC(2027, 3, 1, -9, 0, 0) };
    const body = buildCalendar({
      name: 'UniCou timetable',
      stamp: AT,
      term: currentTerm(AT),
      events: [
        {
          kind: 'weekly',
          uid: 'meeting-jp-1@unicou',
          summary: '日本語 A',
          weekday: 2,
          start_time: '10:00',
          end_time: '11:30',
          tz: 'Asia/Tokyo',
          term,
        },
        {
          kind: 'weekly',
          uid: 'meeting-jp-2@unicou',
          summary: '日本語 B',
          weekday: 4,
          start_time: '13:00',
          end_time: '14:30',
          tz: 'Asia/Tokyo',
          term,
        },
      ],
    });
    expect(body).toContain('DTSTART;TZID=Asia/Tokyo:20260901T100000');
    expect(body).toContain('DTEND;TZID=Asia/Tokyo:20260901T113000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270331T145959Z');
    expect((body.match(/TZID:Asia\/Tokyo\r\n/g) ?? []).length).toBe(1);
    expect((body.match(/BEGIN:VTIMEZONE/g) ?? []).length).toBe(2);
    expect(body.indexOf('TZID:Asia/Taipei')).toBeLessThan(body.indexOf('TZID:Asia/Tokyo'));
  });

  it('handles America/New_York terms starting in summer time and winter time', () => {
    const summerTerm = { start: Date.UTC(2026, 7, 1, 4, 0, 0), end: Date.UTC(2027, 0, 1, 5, 0, 0) };
    const winterTerm = { start: Date.UTC(2027, 0, 1, 5, 0, 0), end: Date.UTC(2027, 7, 1, 4, 0, 0) };
    expect(firstLocalDate(summerTerm.start, 1, 'America/New_York')).toBe('20260803');
    expect(firstLocalDate(winterTerm.start, 5, 'America/New_York')).toBe('20270101');
    const body = buildCalendar({
      name: 'UniCou timetable',
      stamp: AT,
      term: currentTerm(AT),
      events: [
        {
          kind: 'weekly',
          uid: 'ny-summer@unicou',
          summary: 'Fall US',
          weekday: 1,
          start_time: '09:00',
          end_time: '10:30',
          tz: 'America/New_York',
          term: summerTerm,
        },
        {
          kind: 'weekly',
          uid: 'ny-winter@unicou',
          summary: 'Spring US',
          weekday: 5,
          start_time: '14:00',
          end_time: '15:30',
          tz: 'America/New_York',
          term: winterTerm,
        },
      ],
    });
    expect(body).toContain('DTSTART;TZID=America/New_York:20260803T090000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270101T045959Z');
    expect(body).toContain('DTSTART;TZID=America/New_York:20270101T140000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270801T035959Z');
    expect(body).toContain('TZID:America/New_York\r\nBEGIN:DAYLIGHT');
    expect(body).toContain('RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU');
    expect(body).toContain('RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU');
  });
});
