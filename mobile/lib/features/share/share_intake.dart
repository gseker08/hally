import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// Something another app shared into Hally (a school message, a screenshot, a PDF page photo…).
sealed class SharedItem {
  const SharedItem();
}

class SharedText extends SharedItem {
  const SharedText(this.text);
  final String text;
}

class SharedImage extends SharedItem {
  const SharedImage(this.path, this.mimeType);
  final String path;
  final String mimeType;
}

/// A PDF (an exam schedule, a school letter).
class SharedPdf extends SharedItem {
  const SharedPdf(this.path);
  final String path;
}

/// WhatsApp's "Export chat" file: .txt on Android, .zip on iPhone.
class SharedChatFile extends SharedItem {
  const SharedChatFile(this.path);
  final String path;
}

/// Source of shared content. The real implementation wraps the OS share sheet; tests use [NoShareIntake].
abstract interface class ShareIntake {
  /// Content the app was launched with (cold start); empty when none.
  Future<List<SharedItem>> initial();

  /// Content shared while the app is running (one list per share).
  Stream<List<SharedItem>> stream();

  /// Marks the current share as consumed so it isn't replayed on next launch.
  void reset();
}

class NoShareIntake implements ShareIntake {
  const NoShareIntake();
  @override
  Future<List<SharedItem>> initial() async => const [];
  @override
  Stream<List<SharedItem>> stream() => const Stream.empty();
  @override
  void reset() {}
}

class PlatformShareIntake implements ShareIntake {
  @override
  Future<List<SharedItem>> initial() async => mapAll(await ReceiveSharingIntent.instance.getInitialMedia());

  @override
  Stream<List<SharedItem>> stream() => ReceiveSharingIntent.instance.getMediaStream().map(mapAll).where((i) => i.isNotEmpty);

  @override
  void reset() => ReceiveSharingIntent.instance.reset();

  /// Several screenshots/PDFs can arrive together; they are read as one capture. A chat export wins over everything else.
  static List<SharedItem> mapAll(List<SharedMediaFile> files) {
    final items = [for (final f in files) mapShared(f.type.name, f.path, f.mimeType)].whereType<SharedItem>().toList();
    final chat = items.whereType<SharedChatFile>().firstOrNull;
    return chat != null ? [chat] : items.take(maxSharedItems).toList();
  }
}

/// Same as the server's per-capture file limit.
const maxSharedItems = 6;

/// Maps a raw share to a [SharedItem]. Pure so it can be unit-tested.
///
/// Android reports a shared *file* of type text/plain (WhatsApp's chat export) as type "text" with a file path as its value.
SharedItem? mapShared(String type, String value, String? mimeType) {
  final lower = value.toLowerCase();
  final looksLikeFile = value.startsWith('/') && !value.contains('\n');
  if (looksLikeFile && (lower.endsWith('.zip') || mimeType == 'application/zip' || (lower.endsWith('.txt') && (type == 'text' || type == 'file')))) {
    return SharedChatFile(value);
  }
  if (looksLikeFile && (lower.endsWith('.pdf') || mimeType == 'application/pdf')) return SharedPdf(value);
  switch (type) {
    case 'text':
    case 'url':
      final text = value.trim();
      return text.isEmpty ? null : SharedText(text.length > 19000 ? text.substring(0, 19000) : text);
    case 'image':
      return SharedImage(value, mimeType ?? _mimeFromPath(value));
    default:
      return null; // video / other files are not supported
  }
}

String _mimeFromPath(String path) {
  final p = path.toLowerCase();
  if (p.endsWith('.png')) return 'image/png';
  if (p.endsWith('.heic')) return 'image/heic';
  if (p.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

final shareIntakeProvider = Provider<ShareIntake>((ref) {
  if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return const NoShareIntake();
  return PlatformShareIntake();
});
