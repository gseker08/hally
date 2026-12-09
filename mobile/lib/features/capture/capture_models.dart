class ProposalPayload {
  const ProposalPayload({
    required this.title,
    this.notes,
    this.date,
    this.time,
    this.location,
    this.childId,
    this.childIds = const [],
    this.assigneeUserId,
    this.needsInfo = const [],
    this.confidence = 'medium',
    this.sourceQuote,
  });

  factory ProposalPayload.fromJson(Map<String, dynamic> j) => ProposalPayload(
        title: j['title'] as String,
        notes: j['notes'] as String?,
        date: j['date'] as String?,
        time: j['time'] as String?,
        location: j['location'] as String?,
        childId: j['childId'] as String?,
        childIds: [for (final c in (j['childIds'] as List? ?? const [])) c as String],
        assigneeUserId: j['assigneeUserId'] as String?,
        needsInfo: [for (final n in (j['needsInfo'] as List? ?? const [])) n as String],
        confidence: (j['confidence'] as String?) ?? 'medium',
        sourceQuote: j['sourceQuote'] as String?,
      );

  final String title;
  final String? notes;
  final String? date;
  final String? time;
  final String? location;
  final String? childId;
  final List<String> childIds;
  final String? assigneeUserId;

  /// Children this item is tagged with (older payloads only carry [childId]).
  List<String> get effectiveChildIds => childIds.isNotEmpty ? childIds : [if (childId != null) childId!];
  final List<String> needsInfo;
  final String confidence;
  final String? sourceQuote;
}

class Proposal {
  const Proposal({required this.id, required this.kind, required this.status, required this.payload, this.source, this.createdAt});

  factory Proposal.fromJson(Map<String, dynamic> j) => Proposal(
        id: j['id'] as String,
        kind: j['kind'] as String,
        status: j['status'] as String,
        payload: ProposalPayload.fromJson(j['payload'] as Map<String, dynamic>),
        source: j['source'] as String?,
        createdAt: j['createdAt'] == null ? null : DateTime.parse(j['createdAt'] as String).toLocal(),
      );

  final String id;
  final String kind;
  final String status;
  final ProposalPayload payload;

  /// Where it came from: Camera, Gallery, Screenshot, Share, Text, Clipboard, Voice or Assistant; null when unknown.
  final String? source;
  final DateTime? createdAt;

  bool get isEvent => kind == 'CreateEvent';
}

class CaptureResult {
  const CaptureResult({
    required this.id,
    required this.status,
    required this.failureCode,
    required this.proposals,
    required this.duplicatesSkipped,
    this.skipped = const [],
  });

  factory CaptureResult.fromJson(Map<String, dynamic> j) => CaptureResult(
        id: j['id'] as String,
        status: j['status'] as String,
        failureCode: j['failureCode'] as String?,
        proposals: [for (final p in j['proposals'] as List) Proposal.fromJson(p as Map<String, dynamic>)],
        duplicatesSkipped: (j['duplicatesSkipped'] as num?)?.toInt() ?? 0,
        skipped: [for (final s in (j['skipped'] as List? ?? const [])) SkippedItem.fromJson(s as Map<String, dynamic>)],
      );

  final String id;
  final String status;
  final String? failureCode;
  final List<Proposal> proposals;
  final int duplicatesSkipped;

  /// Items not offered again because they are already in the calendar or task list.
  final List<SkippedItem> skipped;

  bool get failed => status == 'Failed';
}

/// User edits applied when approving a proposal.
class ProposalEdits {
  const ProposalEdits({this.title, this.date, this.time, this.assigneeUserId});

  final String? title;
  final String? date;
  final String? time;
  final String? assigneeUserId;

  Map<String, dynamic> toJson() => {
        if (title != null) 'title': title,
        if (date != null) 'date': date,
        if (time != null) 'time': time,
        if (assigneeUserId != null) 'assigneeUserId': assigneeUserId,
      };
}

/// Something found in a capture that is already in the family's calendar or tasks.
class SkippedItem {
  const SkippedItem({required this.kind, required this.title, this.date});

  factory SkippedItem.fromJson(Map<String, dynamic> j) =>
      SkippedItem(kind: j['kind'] as String, title: j['title'] as String, date: j['date'] as String?);

  final String kind;
  final String title;
  final String? date;
}

/// A file sent with a capture.
class CaptureUpload {
  const CaptureUpload(this.bytes, this.fileName, this.contentType);

  final List<int> bytes;
  final String fileName;
  final String contentType;
}
