import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_client.dart';
import '../../core/api/api_error_text.dart';
import '../../core/auth/auth_repository.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../core/locale/units.dart';
import '../../l10n/gen/app_localizations.dart';
import '../family/children.dart';
import '../screen_time/screen_time_repository.dart' show formatScreenDuration;

/// What the parents decided for one app on a child's devices.
enum AppRule {
  /// Opens and counts as screen time.
  allowed('Allowed'),

  /// Never opens.
  blocked('Blocked'),

  /// Opens even when the time is up and doesn't count.
  free('Free');

  const AppRule(this.api);

  final String api;

  static AppRule parse(String? s) => values.firstWhere((r) => r.api == s, orElse: () => AppRule.allowed);
}

class ChildApp {
  const ChildApp({required this.package, required this.label, required this.rule, this.pending = false, this.todaySeconds = 0});

  factory ChildApp.fromJson(Map<String, dynamic> j) => ChildApp(
        package: j['package'] as String,
        label: j['label'] as String? ?? j['package'] as String,
        rule: AppRule.parse(j['rule'] as String?),
        pending: j['pending'] as bool? ?? false,
        todaySeconds: j['todaySeconds'] as int? ?? 0,
      );

  final String package;
  final String label;
  final AppRule rule;

  /// Installed after the first report and nobody decided yet (blocked until then).
  final bool pending;
  final int todaySeconds;
}

abstract interface class ChildAppsRepository {
  Future<List<ChildApp>> list(String familyId, String childId);
  Future<List<ChildApp>> set(String familyId, String childId, String package, AppRule rule);
}

class ApiChildAppsRepository implements ChildAppsRepository {
  ApiChildAppsRepository(this._api);

  final ApiClient _api;

  String _p(String familyId, String childId) => '/api/v1/families/$familyId/children/$childId/apps';

  static List<ChildApp> _list(Object? data) => [for (final j in data! as List) ChildApp.fromJson(j as Map<String, dynamic>)];

  @override
  Future<List<ChildApp>> list(String familyId, String childId) async {
    try {
      return _list((await _api.dio.get<List<dynamic>>(_p(familyId, childId))).data);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<List<ChildApp>> set(String familyId, String childId, String package, AppRule rule) async {
    try {
      return _list((await _api.dio.put<List<dynamic>>('${_p(familyId, childId)}/${Uri.encodeComponent(package)}', data: {'rule': rule.api})).data);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }
}

final childAppsRepositoryProvider = Provider<ChildAppsRepository>((ref) => ApiChildAppsRepository(ref.watch(apiClientProvider)));

final childAppsProvider = FutureProvider.autoDispose.family<List<ChildApp>, (String, String)>((ref, key) => ref.watch(childAppsRepositoryProvider).list(key.$1, key.$2));

/// "Uygulamalar": every app on the child's devices with Açık / Kapalı / Serbest. Parents only.
class ChildAppsScreen extends ConsumerStatefulWidget {
  const ChildAppsScreen({super.key, required this.childId});

  final String childId;

  @override
  ConsumerState<ChildAppsScreen> createState() => _ChildAppsScreenState();
}

class _ChildAppsScreenState extends ConsumerState<ChildAppsScreen> {
  List<ChildApp>? _apps;

  Future<void> _set(String familyId, ChildApp app, AppRule rule) async {
    final l10n = AppLocalizations.of(context);
    try {
      final apps = await ref.read(childAppsRepositoryProvider).set(familyId, widget.childId, app.package, rule);
      if (mounted) setState(() => _apps = apps);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = ref.watch(meProvider).valueOrNull?.primaryFamily?.id;
    if (familyId == null) return const Scaffold(body: HallyLoading());
    final child = watchChildren(ref, familyId).where((c) => c.id == widget.childId).firstOrNull;
    final key = (familyId, widget.childId);
    final async = ref.watch(childAppsProvider(key));
    return Scaffold(
      appBar: AppBar(title: Text(child == null ? l10n.childAppsTitle : '${child.firstName} · ${l10n.childAppsTitle}')),
      body: async.when(
        loading: () => const HallyLoading(),
        error: (_, __) => HallyErrorState(onRetry: () => ref.invalidate(childAppsProvider(key))),
        data: (loaded) {
          final apps = _apps ?? loaded;
          if (apps.isEmpty) {
            return HallyEmptyState(icon: Icons.apps_rounded, title: l10n.childAppsTitle, body: l10n.childAppsEmpty);
          }
          return RefreshIndicator(
            onRefresh: () async {
              _apps = null;
              ref.invalidate(childAppsProvider(key));
              await ref.read(childAppsProvider(key).future);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xxl),
              children: [
                Text(l10n.childAppsBody, style: theme.textTheme.bodySmall),
                const SizedBox(height: HallySpace.sm),
                for (final app in apps.where((a) => a.pending)) _NewAppCard(app: app, onDecide: (rule) => _set(familyId, app, rule)),
                Card(
                  child: Column(
                    children: [
                      for (final app in apps.where((a) => !a.pending)) _AppRow(app: app, onChanged: (rule) => _set(familyId, app, rule)),
                    ],
                  ),
                ),
                const SizedBox(height: HallySpace.sm),
                Text(l10n.childAppsLegend, style: theme.textTheme.bodySmall),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AppRow extends StatelessWidget {
  const _AppRow({required this.app, required this.onChanged});

  final ChildApp app;
  final ValueChanged<AppRule> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final detail = switch (app.rule) {
      AppRule.free => l10n.childAppsFreeDetail,
      _ => l10n.screenTimeToday(formatScreenDuration(app.todaySeconds, lang: langOf(context))),
    };
    return Padding(
      key: Key('apps.${app.package}'),
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.md, vertical: HallySpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                child: Text(app.label.isEmpty ? '?' : app.label.characters.first.toUpperCase(), style: theme.textTheme.titleSmall),
              ),
              const SizedBox(width: HallySpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(app.label, style: theme.textTheme.titleSmall, overflow: TextOverflow.ellipsis),
                    Text(detail, style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: HallySpace.xs),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<AppRule>(
              showSelectedIcon: false,
              style: const ButtonStyle(visualDensity: VisualDensity.compact),
              segments: [
                ButtonSegment(value: AppRule.allowed, label: Text(l10n.childAppsAllowed, key: Key('apps.${app.package}.allowed'))),
                ButtonSegment(value: AppRule.blocked, label: Text(l10n.childAppsBlocked, key: Key('apps.${app.package}.blocked'))),
                ButtonSegment(value: AppRule.free, label: Text(l10n.childAppsFree, key: Key('apps.${app.package}.free'))),
              ],
              selected: {app.rule},
              onSelectionChanged: (s) => onChanged(s.first),
            ),
          ),
        ],
      ),
    );
  }
}

/// An app installed after the first report: blocked until a parent decides.
class _NewAppCard extends StatelessWidget {
  const _NewAppCard({required this.app, required this.onDecide});

  final ChildApp app;
  final ValueChanged<AppRule> onDecide;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Card(
      key: Key('apps.new.${app.package}'),
      color: HallyColors.softOf(HallyColors.apricot, theme.brightness),
      child: Padding(
        padding: const EdgeInsets.all(HallySpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.childAppsNew(app.label), style: theme.textTheme.titleSmall),
            Text(l10n.childAppsNewBody, style: theme.textTheme.bodySmall),
            const SizedBox(height: HallySpace.sm),
            Wrap(
              spacing: HallySpace.sm,
              children: [
                FilledButton(key: Key('apps.new.${app.package}.allow'), onPressed: () => onDecide(AppRule.allowed), child: Text(l10n.childAppsAllow)),
                OutlinedButton(key: Key('apps.new.${app.package}.keep'), onPressed: () => onDecide(AppRule.blocked), child: Text(l10n.childAppsKeepBlocked)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
