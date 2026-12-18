import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/api/api_client.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/brand_motion.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import 'family_photos.dart';
import 'family_repository.dart';
import 'package:hally/core/design/icons.dart';

/// Invite token waiting for the user to sign in (from a deep link opened while signed out).
final pendingInviteTokenProvider = StateProvider<String?>((ref) => null);

/// Back arrow for the join screens: pops when there is a previous screen,
/// otherwise (opened from a link) returns to Welcome, which sends a signed-in user to Today.
class _JoinBackButton extends ConsumerWidget {
  const _JoinBackButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return BackButton(
      key: const Key('join.back'),
      onPressed: () {
        // Leaving the invite: a waiting token would otherwise send the user straight back here.
        ref.read(pendingInviteTokenProvider.notifier).state = null;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/welcome');
        }
      },
    );
  }
}

final invitationPreviewProvider =
    FutureProvider.autoDispose.family<InvitationPreview, String>((ref, token) => ref.watch(familyRepositoryProvider).preview(token));

/// Paste an invite link or code. Reached from Welcome ("I have an invite link").
class EnterInviteScreen extends StatefulWidget {
  const EnterInviteScreen({super.key});

  @override
  State<EnterInviteScreen> createState() => _EnterInviteScreenState();
}

class _EnterInviteScreenState extends State<EnterInviteScreen> {
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(leading: const _JoinBackButton(), title: Text(l10n.joinTitle)),
      body: HallyPage(
        bottom: FilledButton(
          onPressed: () {
            final token = parseInviteToken(_input.text);
            if (token.isNotEmpty) context.push('/i/$token');
          },
          child: Text(l10n.joinContinue),
        ),
        children: [
          TextField(controller: _input, decoration: InputDecoration(labelText: l10n.joinCodeLabel)),
        ],
      ),
    );
  }
}

/// Deep link target for https://{host}/i/{token}.
class JoinFamilyScreen extends ConsumerStatefulWidget {
  const JoinFamilyScreen({super.key, required this.token});

  final String token;

  @override
  ConsumerState<JoinFamilyScreen> createState() => _JoinFamilyScreenState();
}

class _JoinFamilyScreenState extends ConsumerState<JoinFamilyScreen> {
  bool _busy = false;

  Future<void> _accept(bool signedIn) async {
    if (!signedIn) {
      ref.read(pendingInviteTokenProvider.notifier).state = widget.token;
      context.go('/sign-in');
      return;
    }

    setState(() => _busy = true);
    try {
      final familyId = await ref.read(familyRepositoryProvider).accept(widget.token);
      ref.read(analyticsProvider).track(AnalyticsEvent.invitationAccepted);
      ref.read(pendingInviteTokenProvider.notifier).state = null;
      final me = await ref.refresh(meProvider.future);
      if (!mounted) return;
      // A parent who joins sets up their own Today too (the wizard starts at the areas, the children are there).
      final joined = me?.families.where((f) => f.id == familyId).firstOrNull;
      final parent = joined != null && !joined.isCaregiver;
      // A second parent completes the pair: the faces become the cherries for a moment.
      if (parent) await showFamilyJoinMoment(context);
      if (!mounted) return;
      context.go(parent ? '/setup?familyId=$familyId&next=${Uri.encodeComponent('/today')}' : '/today');
    } catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        // The joiner cannot upgrade someone else's family: explain who can.
        final text = e is ApiException && e.needsPlus ? l10n.joinFamilyFull : l10n.errorGeneric;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final preview = ref.watch(invitationPreviewProvider(widget.token));
    final signedIn = ref.watch(meProvider).value != null;
    return Scaffold(
      appBar: AppBar(leading: const _JoinBackButton(), title: Text(l10n.joinTitle)),
      body: preview.when(
        loading: () => const HallyLoading(),
        error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(invitationPreviewProvider(widget.token))),
        data: (p) => HallyPage(
          bottom: p.isPending
              ? FilledButton(
                  key: const Key('join.accept'),
                  onPressed: _busy ? null : () => _accept(signedIn),
                  child: Text(l10n.joinAccept),
                )
              : null,
          children: [
            PhotoCircle(
              key: const Key('join.photo'),
              url: p.isPending ? p.photoUrl : null,
              size: 80,
              fallback: CircleAvatar(
                radius: 40,
                backgroundColor: HallyColors.softOf(HallyColors.cherry, Theme.of(context).brightness),
                child: Icon(HallyIcons.usersThree, size: 40, color: HallyColors.readableOn(HallyColors.cherry, Theme.of(context).brightness)),
              ),
            ),
            const SizedBox(height: HallySpace.lg),
            Text(
              switch (p.status) {
                'pending' => l10n.joinBody(p.invitedBy, p.familyName),
                'expired' || 'revoked' => l10n.joinExpired,
                _ => l10n.joinUsed,
              },
              style: Theme.of(context).textTheme.titleLarge,
            ),
            if (p.isPending && p.role == 'caregiver') ...[
              const SizedBox(height: HallySpace.md),
              Text(p.kinship != null ? l10n.joinAsRelative : l10n.joinAsCaregiver,
                  key: const Key('join.caregiver'), style: Theme.of(context).textTheme.bodyLarge),
            ],
          ],
        ),
      ),
    );
  }
}
