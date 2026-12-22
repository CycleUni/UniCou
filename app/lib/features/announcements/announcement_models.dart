import '../../shared/paging/paged.dart';

int? _intOrNull(Object? v) => v is num ? v.toInt() : null;

/// An announcement attachment (`announcement` upload: PDF or image).
class AnnAttachment {
  const AnnAttachment({required this.fileId, this.name, this.contentType = '', this.sizeBytes});

  factory AnnAttachment.fromJson(Map<String, dynamic> j) => AnnAttachment(
    fileId: j['file_id'] as String,
    name: j['name'] as String?,
    contentType: j['content_type'] as String? ?? '',
    sizeBytes: _intOrNull(j['size_bytes']),
  );

  final String fileId;
  final String? name;
  final String contentType;
  final int? sizeBytes;

  String get displayName => name ?? fileId;
  bool get isImage => contentType.startsWith('image/');
}

/// `announcements` row as the API returns it (T-FBK-01, S-FBK-01; SDD §9.2 announcements).
class Announcement {
  const Announcement({
    required this.id,
    required this.courseId,
    required this.title,
    this.body = '',
    this.authorId,
    this.authorName,
    this.publishedAt = 0,
    this.updatedAt = 0,
    this.edited = false,
    this.isRead = false,
    this.attachments = const [],
    this.rev,
  });

  factory Announcement.fromJson(Map<String, dynamic> j) {
    final author = j['author'] is Map ? Map<String, dynamic>.from(j['author'] as Map) : const <String, dynamic>{};
    return Announcement(
      id: j['id'] as String,
      courseId: j['course_id'] as String? ?? '',
      title: j['title'] as String? ?? '',
      body: j['body'] as String? ?? '',
      authorId: author['id'] as String?,
      authorName: author['display_name'] as String?,
      publishedAt: _intOrNull(j['published_at']) ?? 0,
      updatedAt: _intOrNull(j['updated_at']) ?? 0,
      edited: j['edited'] == true,
      isRead: j['is_read'] == true,
      attachments: [
        for (final a in j['attachments'] as List<dynamic>? ?? const []) AnnAttachment.fromJson(Map<String, dynamic>.from(a as Map)),
      ],
      rev: _intOrNull(j['rev']),
    );
  }

  final String id;
  final String courseId;
  final String title;
  final String body;
  final String? authorId;
  final String? authorName;

  /// Epoch ms.
  final int publishedAt;
  final int updatedAt;
  final bool edited;

  /// The viewer's own read mark (S-FBK-01).
  final bool isRead;
  final List<AnnAttachment> attachments;

  /// Staff only (optimistic lock for PATCH).
  final int? rev;

  Announcement asRead() => withRead(true);

  Announcement withRead(bool read) => Announcement(
    id: id,
    courseId: courseId,
    title: title,
    body: body,
    authorId: authorId,
    authorName: authorName,
    publishedAt: publishedAt,
    updatedAt: updatedAt,
    edited: edited,
    isRead: read,
    attachments: attachments,
    rev: rev,
  );
}

/// One list page plus the viewer's unread count for the whole course.
class AnnouncementPage {
  const AnnouncementPage(this.page, this.unreadCount);

  factory AnnouncementPage.fromJson(Map<String, dynamic> j) =>
      AnnouncementPage(Page.fromJson(j, Announcement.fromJson), _intOrNull(j['unread_count']) ?? 0);

  final Page<Announcement> page;
  final int unreadCount;
}

/// What the editor sends.
class AnnouncementDraft {
  const AnnouncementDraft({required this.title, required this.body, required this.attachmentIds});
  final String title;
  final String body;
  final List<String> attachmentIds;
}
