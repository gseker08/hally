import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';

import '../../core/auth/auth_repository.dart';
import '../capture/chat_import_screen.dart';
import '../capture/intake_screen.dart';
import 'share_intake.dart';

/// Wraps the signed-in shell: anything shared into Hally opens the intake (or chat import) screen before it is read.
/// Shares that arrive before sign-in are picked up on cold start once the user reaches the shell.
class ShareListener extends ConsumerStatefulWidget {
  const ShareListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShareListener> createState() => _ShareListenerState();
}

class _ShareListenerState extends ConsumerState<ShareListener> {
  StreamSubscription<List<SharedItem>>? _sub;

  @override
  void initState() {
    super.initState();
    final intake = ref.read(shareIntakeProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final first = await intake.initial();
      if (first.isNotEmpty) _handle(first);
    });
    _sub = intake.stream().listen(_handle);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// A WhatsApp chat export opens the chat import screen; anything else (messages, screenshots, PDFs) the intake screen.
  void _handle(List<SharedItem> items) {
    final familyId = ref.read(meProvider).valueOrNull?.primaryFamily?.id;
    if (!mounted || familyId == null || items.isEmpty) return;
    ref.read(shareIntakeProvider).reset();
    final router = GoRouter.of(context);
    if (items.first case SharedChatFile(:final path)) {
      ref.read(pendingChatFileProvider.notifier).state = path;
      router.push('/capture/chat/import');
    } else {
      ref.read(pendingIntakeProvider.notifier).state = IntakeRequest(items, source: 'Share');
      router.push('/capture/intake');
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
