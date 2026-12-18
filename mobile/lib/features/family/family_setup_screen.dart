import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/analytics/analytics.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../capture/capture_repository.dart';
import '../demo/demo_repository.dart';
import 'family_repository.dart';
import '../../core/locale/app_language.dart';
import '../../core/api/api_error_text.dart';
import '../../core/api/api_client.dart';

/// IANA zones offered at setup, launch markets first.
const supportedTimeZones = [
  'Europe/Istanbul',
  'Europe/London',
  'Europe/Berlin',
  'America/New_York',
  'America/Chicago',
  'America/Los_Angeles',
];

/// The setup wizard right after creating a family: its first step goes back to the name screen.
String setupAfterCreate(String familyId) =>
    '/setup?familyId=$familyId&back=name&next=${Uri.encodeComponent('/family/$familyId/invite')}';

/// Creates the family; with [familyId] it fixes the name of the family just created instead
/// (the setup wizard's back arrow comes here), so going back never opens a second family.
class FamilySetupScreen extends ConsumerStatefulWidget {
  const FamilySetupScreen({super.key, this.familyId});

  final String? familyId;

  @override
  ConsumerState<FamilySetupScreen> createState() => _FamilySetupScreenState();
}

class _FamilySetupScreenState extends ConsumerState<FamilySetupScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  String? _timeZone;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.familyId case final id?) {
      ref.read(familyRepositoryProvider).get(id).then((f) {
        if (!mounted) return;
        setState(() {
          if (_name.text.isEmpty) _name.text = f.name;
          _timeZone ??= supportedTimeZones.contains(f.timeZoneId) ? f.timeZoneId : null;
        });
      }, onError: (_) {});
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit(String timeZone) async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      if (widget.familyId case final id?) {
        await ref.read(familyRepositoryProvider).update(id, name: _name.text.trim(), timeZoneId: timeZone);
        ref.invalidate(familyProvider(id));
        final _ = await ref.refresh(meProvider.future);
        if (mounted) context.go(setupAfterCreate(id));
        return;
      }
      final family = await ref.read(familyRepositoryProvider).create(_name.text.trim(), timeZone);
      ref.read(analyticsProvider).track(AnalyticsEvent.familyCreated, {'time_zone': timeZone});
      await _saveDemoItems(family.id);
      // Wait for the profile with the new family: navigating while it still says "no family" let the router send
      // the parent back to /family/new and on to Today, so the setup wizard never showed.
      final _ = await ref.refresh(meProvider.future);
      if (mounted) context.go(setupAfterCreate(family.id));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException && e.code == 'family.limit_reached' ? AppLocalizations.of(context).familyLimitReached : apiErrorText(AppLocalizations.of(context), e))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Save these to your family": the sample scanned before sign-up is captured for real, so its
  /// proposals wait for approval on Today. Best effort: onboarding continues if it fails.
  Future<void> _saveDemoItems(String familyId) async {
    final text = ref.read(pendingDemoTextProvider);
    if (text == null) return;
    ref.read(pendingDemoTextProvider.notifier).state = null;
    try {
      await ref.read(captureRepositoryProvider).captureText(familyId, text, source: 'Text');
    } catch (_) {
      // The user can capture again from Today.
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final defaultZone = defaultTimeZoneFor(Localizations.localeOf(context).languageCode);
    final zone = _timeZone ?? defaultZone;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.familySetupTitle)),
      body: Form(
        key: _form,
        child: HallyPage(
          bottom: FilledButton(
            key: const Key('familySetup.create'),
            onPressed: _busy ? null : () => _submit(zone),
            child: _busy
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(widget.familyId == null ? l10n.familySetupCreate : l10n.setupContinue),
          ),
          children: [
            TextFormField(
              key: const Key('familySetup.name'),
              controller: _name,
              maxLength: 80,
              decoration: InputDecoration(labelText: l10n.familySetupNameLabel, hintText: l10n.familySetupNameHint),
              validator: (v) => (v == null || v.trim().isEmpty) ? l10n.familyNameRequired : null,
            ),
            const SizedBox(height: HallySpace.md),
            DropdownButtonFormField<String>(
              initialValue: zone,
              decoration: InputDecoration(labelText: l10n.familySetupTimeZone(zone)),
              items: [for (final z in supportedTimeZones) DropdownMenuItem(value: z, child: Text(z))],
              onChanged: (z) => setState(() => _timeZone = z),
            ),
            // A caregiver or relative lands here too: one who never joined, or whose access ended or was taken back.
            if (widget.familyId == null) ...[
              const SizedBox(height: HallySpace.xl),
              Card(
                key: const Key('familySetup.join'),
                child: Padding(
                  padding: const EdgeInsets.all(HallySpace.md),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l10n.familySetupJoinTitle, style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: HallySpace.xs),
                      Text(l10n.familySetupJoinBody, style: Theme.of(context).textTheme.bodyMedium),
                      const SizedBox(height: HallySpace.sm),
                      OutlinedButton(
                        key: const Key('familySetup.joinButton'),
                        onPressed: () => context.push('/join'),
                        child: Text(l10n.welcomeHaveInvite),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
