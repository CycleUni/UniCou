import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/core/realtime/live_socket.dart';
import 'package:unicou_app/core/realtime/live_state.dart';
import 'package:unicou_app/features/announcements/announcement_live.dart';
import 'package:unicou_app/features/announcements/announcement_models.dart';
import 'package:unicou_app/features/discussions/discussion_live.dart';
import 'package:unicou_app/features/discussions/discussion_models.dart';

ContentEvent ev(String type, Map<String, Object?> data) =>
    ContentEvent.parse(LiveEnvelope(type: type, seq: 0, ts: 1, data: {'course_id': 'c1', ...data}))!;

Map<String, Object?> annItem(String id, {int rev = 0, String title = 'T', int updated = 100}) => {
  'id': id,
  'course_id': 'c1',
  'title': title,
  'body': 'b',
  'author': {'id': 'u1', 'display_name': 'T'},
  'published_at': 100,
  'updated_at': updated,
  'edited': false,
  'attachments': [
    {'file_id': 'f1', 'name': 'a.pdf', 'content_type': 'application/pdf', 'size_bytes': 5},
  ],
  'rev': rev,
};

Announcement ann(String id, {int? rev, int updated = 100, bool read = false}) =>
    Announcement(id: id, courseId: 'c1', title: 'T', updatedAt: updated, isRead: read, rev: rev);

Map<String, Object?> topicItem(String id, {int count = 0}) => {
  'id': id,
  'course_id': 'c1',
  'title': 'W3',
  'body': '',
  'author': {'id': 'u1', 'display_name': 'T'},
  'replies_open': true,
  'reply_count': count,
  'last_reply_at': null,
  'created_at': 10,
  'updated_at': 10,
};

Map<String, Object?> replyItem(String id, {String author = 'u2', bool staff = false}) => {
  'id': id,
  'body': 'hi',
  'created_at': 50,
  'author': {'id': author, 'display_name': 'X', 'staff': staff},
};

void main() {
  group('parse / old versions', () {
    test('an unknown type, or one without an id, is not a content event', () {
      expect(ContentEvent.parse(const LiveEnvelope(type: 'poll.opened', seq: 0, ts: 0)), isNull);
      expect(ContentEvent.parse(const LiveEnvelope(type: 'announcement.changed', seq: 0, ts: 0)), isNull);
    });

    test('every reducer leaves the live state untouched for content events and for types it does not know', () {
      const s = LiveState();
      for (final type in ['announcement.changed', 'discussion.changed', 'message.changed', 'message.open', 'future.thing']) {
        final next = reduceLive(s, LiveEnvelope(type: type, seq: 0, ts: 1, data: const {'id': 'x', 'op': 'create'}));
        expect(identical(next, s), isTrue, reason: type);
      }
    });
  });

  group('announcements', () {
    test('a create is offered, not inserted; one already listed changes nothing; no content asks for a read', () {
      final items = [ann('n1')];
      final f = foldAnnouncement(items, ev('announcement.changed', {'id': 'n2', 'op': 'create', 'rev': 0, 'item': annItem('n2')}));
      expect(f.items, items);
      expect(f.incoming?.id, 'n2');
      expect(f.incoming?.attachments.single.fileId, 'f1');
      expect(
        foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'create', 'rev': 0, 'item': annItem('n1')})).changed,
        isFalse,
      );
      expect(foldAnnouncement(items, ev('announcement.changed', {'id': 'n3', 'op': 'create', 'rev': 0, 'title': 'big'})).fetchId, 'n3');
    });

    test('an update in order replaces the row and keeps the read mark; an old or repeated one is ignored', () {
      final items = [ann('n1', rev: 1, read: true)];
      final up = foldAnnouncement(
        items,
        ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 2, 'item': annItem('n1', rev: 2, title: 'new')}),
      );
      expect(up.items.single.title, 'new');
      expect(up.items.single.isRead, isTrue);
      expect(
        foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 1, 'item': annItem('n1', rev: 1)})).items,
        items,
      );
      expect(
        foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 0, 'item': annItem('n1')})).items,
        items,
      );
    });

    test('a skipped revision, or an update without content, asks for one read of that item', () {
      final items = [ann('n1', rev: 1)];
      expect(
        foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 5, 'item': annItem('n1', rev: 5)})).fetchId,
        'n1',
      );
      expect(foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 2})).fetchId, 'n1');
    });

    test('a student (no rev on the row) goes by updated_at; an update for a row not loaded is ignored; delete removes', () {
      final items = [ann('n1', updated: 200)];
      expect(
        foldAnnouncement(
          items,
          ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 1, 'updated_at': 150, 'item': annItem('n1', rev: 1)}),
        ).items,
        items,
      );
      final up = foldAnnouncement(
        items,
        ev('announcement.changed', {'id': 'n1', 'op': 'update', 'rev': 1, 'updated_at': 300, 'item': annItem('n1', rev: 1, updated: 300)}),
      );
      expect(up.items.single.updatedAt, 300);
      expect(
        foldAnnouncement(items, ev('announcement.changed', {'id': 'zz', 'op': 'update', 'rev': 1, 'item': annItem('zz')})).changed,
        isFalse,
      );
      expect(foldAnnouncement(items, ev('announcement.changed', {'id': 'n1', 'op': 'delete', 'rev': 2})).items, isEmpty);
    });
  });

  group('discussions', () {
    final topics = [DiscussionTopic(id: 't1', courseId: 'c1', title: 'W3', replyCount: 1)];

    test('topic create is offered; update replaces; delete removes; replies move the count', () {
      expect(foldTopics(topics, ev('discussion.changed', {'id': 't2', 'op': 'topic_create', 'item': topicItem('t2')})).incoming?.id, 't2');
      expect(foldTopics(topics, ev('discussion.changed', {'id': 't2', 'op': 'topic_create'})).fetchId, 't2');
      expect(
        foldTopics(
          topics,
          ev('discussion.changed', {'id': 't1', 'op': 'topic_update', 'item': topicItem('t1', count: 4)}),
        ).items.single.replyCount,
        4,
      );
      expect(foldTopics(topics, ev('discussion.changed', {'id': 't1', 'op': 'topic_delete'})).items, isEmpty);
      final add = foldTopics(
        topics,
        ev('discussion.changed', {
          'id': 't1',
          'op': 'reply_add',
          'replies': [replyItem('r1'), replyItem('r2')],
        }),
      );
      expect(add.items.single.replyCount, 3);
      expect(add.items.single.lastReplyAt, 50);
      expect(
        foldTopics(add.items, ev('discussion.changed', {'id': 't1', 'op': 'reply_delete', 'reply_id': 'r1'})).items.single.replyCount,
        2,
      );
    });

    test('a pushed reply is appended without a read; mine is worked out here; a blocked author is dropped; a duplicate is ignored', () {
      final topic = DiscussionTopic(
        id: 't1',
        courseId: 'c1',
        title: 'W3',
        replies: const [DiscussionReply(id: 'r0', body: 'x')],
      );
      final f = foldTopicPage(
        topic,
        ev('discussion.changed', {
          'id': 't1',
          'op': 'reply_add',
          'replies': [replyItem('r1', author: 'me'), replyItem('r2', author: 'bad'), replyItem('r0')],
        }),
        me: 'me',
        hidden: (id) => id == 'bad',
      );
      expect(f.fetch, isFalse);
      expect(f.topic.replies.map((r) => r.id), ['r0', 'r1']);
      expect(f.topic.replies.last.mine, isTrue);
      expect(f.added, isEmpty); // the viewer's own is not news to them
      final other = foldTopicPage(
        topic,
        ev('discussion.changed', {
          'id': 't1',
          'op': 'reply_add',
          'replies': [replyItem('r9')],
        }),
        me: 'me',
      );
      expect(other.added.single.id, 'r9');
      // Over the size cap the replies are left out: one read.
      expect(foldTopicPage(topic, ev('discussion.changed', {'id': 't1', 'op': 'reply_add'})).fetch, isTrue);
      expect(foldTopicPage(topic, ev('discussion.changed', {'id': 't1', 'op': 'topic_delete'})).gone, isTrue);
      final del = foldTopicPage(f.topic, ev('discussion.changed', {'id': 't1', 'op': 'reply_delete', 'reply_id': 'r1'}));
      expect(del.topic.replies.map((r) => r.id), ['r0']);
    });
  });

  group('messages', () {
    const thread = MessageThread(
      open: true,
      student: ThreadStudent(id: 's1'),
      messages: [],
    );
    Map<String, Object?> msg(String id, {String sender = 's1', bool fromStudent = true}) => {
      'id': id,
      'body': 'hello',
      'created_at': 5,
      'from_student': fromStudent,
      'sender': {'id': sender, 'display_name': 'S'},
    };

    test('a message is appended once; mine comes from the sender id; another thread or no content: nothing / one read', () {
      final f = foldThread(thread, ev('message.changed', {'id': 'm1', 'op': 'send', 'student_id': 's1', 'item': msg('m1')}), me: 's1');
      expect(f.thread.messages.single.mine, isTrue);
      expect(f.added, isNull);
      final other = foldThread(
        thread,
        ev('message.changed', {'id': 'm2', 'op': 'send', 'student_id': 's1', 'item': msg('m2', sender: 't1', fromStudent: false)}),
        me: 's1',
      );
      expect(other.added?.id, 'm2');
      expect(
        foldThread(f.thread, ev('message.changed', {'id': 'm1', 'op': 'send', 'student_id': 's1', 'item': msg('m1')}), me: 's1').thread,
        same(f.thread),
      );
      expect(
        foldThread(thread, ev('message.changed', {'id': 'm3', 'op': 'send', 'student_id': 'other', 'item': msg('m3')})).thread,
        same(thread),
      );
      expect(foldThread(thread, ev('message.changed', {'id': 'm4', 'op': 'send', 'student_id': 's1'})).fetch, isTrue);
      expect(foldThread(thread, ev('message.open', {'open': false})).thread.open, isFalse);
    });

    test('the staff list moves the thread to the top with its new last line; a new thread needs the student', () {
      const list = ThreadList(
        open: true,
        threads: [
          ThreadSummary(
            student: ThreadStudent(id: 's1'),
            lastBody: 'a',
            count: 1,
          ),
          ThreadSummary(
            student: ThreadStudent(id: 's2'),
            lastBody: 'b',
            count: 2,
          ),
        ],
      );
      final f = foldThreads(list, ev('message.changed', {'id': 'm9', 'op': 'send', 'student_id': 's2', 'item': msg('m9', sender: 's2')}));
      expect(f.list.threads.map((t) => t.student.id), ['s2', 's1']);
      expect(f.list.threads.first.count, 3);
      expect(f.list.threads.first.awaitingReply, isTrue);
      expect(
        foldThreads(list, ev('message.changed', {'id': 'm9', 'op': 'send', 'student_id': 's3', 'item': msg('m9', sender: 's3')})).fetch,
        isTrue,
      );
      final withStudent = foldThreads(
        list,
        ev('message.changed', {
          'id': 'm9',
          'op': 'send',
          'student_id': 's3',
          'item': msg('m9', sender: 's3'),
          'student': {'id': 's3', 'display_name': 'C'},
        }),
      );
      expect(withStudent.list.threads.first.student.displayName, 'C');
    });
  });
}
