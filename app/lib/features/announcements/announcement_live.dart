import '../../core/realtime/live_state.dart' show ContentEvent, ContentFold;
import 'announcement_models.dart';

/// Folds an `announcement.changed` event into the loaded list (pure; unit-tested).
///  - create: never inserted here (the list does not move under a finger): offered as `incoming`, or `fetchId` when the event
///    carried no content. One already in the list (this device's own write, a duplicate) changes nothing.
///  - update: replaces the row in place when its `rev` is the next one (the viewer's read mark stays); an event not newer than
///    the row is ignored; a skipped revision, or no content, asks for one read of that item. Not loaded: nothing to do.
///  - delete: removes the row.
ContentFold<Announcement> foldAnnouncement(List<Announcement> items, ContentEvent e) {
  if (e.type != 'announcement.changed') return ContentFold(items);
  final at = items.indexWhere((a) => a.id == e.id);
  switch (e.op) {
    case 'create':
      if (at >= 0) return ContentFold(items);
      final item = e.item;
      return item == null ? ContentFold(items, fetchId: e.id) : ContentFold(items, incoming: Announcement.fromJson(item));
    case 'update':
      if (at < 0) return ContentFold(items);
      final cur = items[at];
      final rev = e.rev;
      final curRev = cur.rev;
      if (rev != null && curRev != null) {
        if (rev <= curRev) return ContentFold(items);
        if (rev > curRev + 1) return ContentFold(items, fetchId: e.id);
      } else if (e.updatedAt != 0 && e.updatedAt <= cur.updatedAt) {
        return ContentFold(items);
      }
      final item = e.item;
      if (item == null) return ContentFold(items, fetchId: e.id);
      final next = Announcement.fromJson(item);
      return ContentFold([...items]..[at] = next.withRead(cur.isRead));
    case 'delete':
      return at < 0 ? ContentFold(items) : ContentFold([...items]..removeAt(at));
  }
  return ContentFold(items);
}
