import 'package:dio/dio.dart' show Response;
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
import 'child_mode_repository.dart';
import '../screen_time/screen_time_repository.dart' show formatScreenDuration;
import '../billing/paywall_screen.dart';
import 'package:hally/core/design/icons.dart';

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

class ChildSite {
  const ChildSite({required this.id, required this.domain, required this.allowed});

  factory ChildSite.fromJson(Map<String, dynamic> j) => ChildSite(id: j['id'] as String, domain: j['domain'] as String, allowed: j['allowed'] as bool? ?? false);

  final String id;
  final String domain;
  final bool allowed;
}

/// The site filter on a child's devices. It runs on the device; the server only keeps these settings.
class WebSettings {
  const WebSettings({this.safe = true, this.allowListOnly = false, this.sites = const []});

  factory WebSettings.fromJson(Map<String, dynamic> j) => WebSettings(
        safe: j['safe'] as bool? ?? true,
        allowListOnly: j['allowListOnly'] as bool? ?? false,
        sites: [for (final s in j['sites'] as List? ?? const []) ChildSite.fromJson(s as Map<String, dynamic>)],
      );

  /// Harmful sites blocked (and safe search for Google, Bing and YouTube).
  final bool safe;

  /// Only the allowed sites open.
  final bool allowListOnly;
  final List<ChildSite> sites;
}

abstract interface class ChildWebRepository {
  Future<WebSettings> get(String familyId, String childId);
  Future<WebSettings> set(String familyId, String childId, {required bool safe, required bool allowListOnly});
  Future<WebSettings> add(String familyId, String childId, String domain, {required bool allowed});
  Future<WebSettings> remove(String familyId, String childId, String siteId);
}

class ApiChildWebRepository implements ChildWebRepository {
  ApiChildWebRepository(this._api);

  final ApiClient _api;

  String _p(String familyId, String childId) => '/api/v1/families/$familyId/children/$childId/web';

  Future<WebSettings> _run(Future<Response<Map<String, dynamic>>> call) async {
    try {
      return WebSettings.fromJson((await call).data!);
    } catch (e) {
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<WebSettings> get(String familyId, String childId) => _run(_api.dio.get<Map<String, dynamic>>(_p(familyId, childId)));

  @override
  Future<WebSettings> set(String familyId, String childId, {required bool safe, required bool allowListOnly}) =>
      _run(_api.dio.put<Map<String, dynamic>>(_p(familyId, childId), data: {'safe': safe, 'allowListOnly': allowListOnly}));

  @override
  Future<WebSettings> add(String familyId, String childId, String domain, {required bool allowed}) =>
      _run(_api.dio.post<Map<String, dynamic>>('${_p(familyId, childId)}/sites', data: {'domain': domain, 'allowed': allowed}));

  @override
  Future<WebSettings> remove(String familyId, String childId, String siteId) => _run(_api.dio.delete<Map<String, dynamic>>('${_p(familyId, childId)}/sites/$siteId'));
}

final childWebRepositoryProvider = Provider<ChildWebRepository>((ref) => ApiChildWebRepository(ref.watch(apiClientProvider)));

final childWebProvider = FutureProvider.autoDispose.family<WebSettings, (String, String)>((ref, key) => ref.watch(childWebRepositoryProvider).get(key.$1, key.$2));

/// "Uygulamalar ve siteler": the apps on the child's devices (Açık / Kapalı / Serbest) and the site filter. Parents only.
class ChildAppsScreen extends StatelessWidget {
  const ChildAppsScreen({super.key, required this.childId, this.sites = false});

  final String childId;

  /// Opens on the Siteler tab.
  final bool sites;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DefaultTabController(
      length: 2,
      initialIndex: sites ? 1 : 0,
      child: Consumer(
        builder: (context, ref, _) {
          final familyId = ref.watch(meProvider).value?.primaryFamily?.id;
          final child = familyId == null ? null : watchChildren(ref, familyId).where((c) => c.id == childId).firstOrNull;
          return Scaffold(
            appBar: AppBar(
              title: Text(child == null ? l10n.childControlTitle : '${child.firstName} · ${l10n.childControlTitle}'),
              bottom: TabBar(tabs: [Tab(key: const Key('control.apps'), text: l10n.childAppsTitle), Tab(key: const Key('control.web'), text: l10n.childWebTab)]),
            ),
            body: familyId == null ? const HallyLoading() : TabBarView(children: [_AppsTab(familyId: familyId, childId: childId), _SitesTab(familyId: familyId, childId: childId)]),
          );
        },
      ),
    );
  }
}

class _AppsTab extends ConsumerStatefulWidget {
  const _AppsTab({required this.familyId, required this.childId});

  final String familyId;
  final String childId;

  @override
  ConsumerState<_AppsTab> createState() => _AppsTabState();
}

class _AppsTabState extends ConsumerState<_AppsTab> {
  List<ChildApp>? _apps;

  Future<void> _set(String familyId, ChildApp app, AppRule rule) async {
    final l10n = AppLocalizations.of(context);
    try {
      final apps = await ref.read(childAppsRepositoryProvider).set(familyId, widget.childId, app.package, rule);
      if (mounted) setState(() => _apps = apps);
    } catch (e) {
      if (mounted && !openPaywallIfLimited(context, e)) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final familyId = widget.familyId;
    final key = (familyId, widget.childId);
    final async = ref.watch(childAppsProvider(key));
    return async.when(
      loading: () => const HallyLoading(),
      error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(childAppsProvider(key))),
      data: (loaded) {
        final apps = _apps ?? loaded;
        // An iPad shows only the apps a parent named there; a child may have both kinds of device.
        final screen = ref.watch(childDeviceScreenProvider(key)).value;
        final ios = (screen?.iosDevices ?? 0) > 0;
        final android = !ios || screen!.devices > screen.iosDevices;
        if (apps.isEmpty) {
          return HallyEmptyState(
            icon: HallyIcons.squaresFour,
            title: l10n.childAppsTitle,
            body: [if (android) l10n.childAppsEmpty, if (ios) l10n.childAppsEmptyIos].join('\n\n'),
          );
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
              Text([if (android) l10n.childAppsBody, if (ios) l10n.childAppsBodyIos].join('\n\n'), style: theme.textTheme.bodySmall),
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
                ButtonSegment(value: AppRule.allowed, label: HallySegmentLabel(l10n.childAppsAllowed, key: Key('apps.${app.package}.allowed'))),
                ButtonSegment(value: AppRule.blocked, label: HallySegmentLabel(l10n.childAppsBlocked, key: Key('apps.${app.package}.blocked'))),
                ButtonSegment(value: AppRule.free, label: HallySegmentLabel(l10n.childAppsFree, key: Key('apps.${app.package}.free'))),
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

class _SitesTab extends ConsumerStatefulWidget {
  const _SitesTab({required this.familyId, required this.childId});

  final String familyId;
  final String childId;

  @override
  ConsumerState<_SitesTab> createState() => _SitesTabState();
}

class _SitesTabState extends ConsumerState<_SitesTab> {
  WebSettings? _web;

  Future<void> _run(Future<WebSettings> Function(ChildWebRepository repo) call) async {
    final l10n = AppLocalizations.of(context);
    try {
      final web = await call(ref.read(childWebRepositoryProvider));
      if (mounted) setState(() => _web = web);
    } catch (e) {
      if (mounted && !openPaywallIfLimited(context, e)) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(l10n, e))));
    }
  }

  Future<void> _add({required bool allowed}) async {
    final domain = await showDialog<String>(context: context, builder: (_) => _SiteDialog(allowed: allowed));
    if (domain == null || domain.trim().isEmpty) return;
    await _run((r) => r.add(widget.familyId, widget.childId, domain.trim(), allowed: allowed));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final key = (widget.familyId, widget.childId);
    return ref.watch(childWebProvider(key)).when(
          loading: () => const HallyLoading(),
          error: (e, _) => HallyErrorState(error: e, onRetry: () => ref.invalidate(childWebProvider(key))),
          data: (loaded) {
            final web = _web ?? loaded;
            Widget list(bool allowed) {
              final sites = web.sites.where((s) => s.allowed == allowed).toList();
              return Card(
                child: Column(
                  children: [
                    for (final site in sites)
                      ListTile(
                        key: Key('web.site.${site.domain}'),
                        dense: true,
                        leading: Icon(allowed ? HallyIcons.checkCircle : HallyIcons.prohibit, color: allowed ? HallyColors.sage : theme.colorScheme.outline),
                        title: Text(site.domain),
                        trailing: IconButton(
                          tooltip: l10n.childWebRemove,
                          icon: const Icon(HallyIcons.x),
                          onPressed: () => _run((r) => r.remove(widget.familyId, widget.childId, site.id)),
                        ),
                      ),
                    ListTile(
                      key: Key(allowed ? 'web.addAllowed' : 'web.add'),
                      dense: true,
                      leading: const Icon(HallyIcons.plus),
                      title: Text(allowed ? l10n.childWebAddAllowed : l10n.childWebAdd),
                      onTap: () => _add(allowed: allowed),
                    ),
                  ],
                ),
              );
            }

            return ListView(
              padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.sm, HallySpace.md, HallySpace.xxl),
              children: [
                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        key: const Key('web.safe'),
                        title: Text(l10n.childWebSafe),
                        subtitle: Text(l10n.childWebSafeBody),
                        value: web.safe,
                        onChanged: (v) => _run((r) => r.set(widget.familyId, widget.childId, safe: v, allowListOnly: web.allowListOnly)),
                      ),
                      SwitchListTile(
                        key: const Key('web.allowOnly'),
                        title: Text(l10n.childWebAllowOnly),
                        subtitle: Text(l10n.childWebAllowOnlyBody),
                        value: web.allowListOnly,
                        onChanged: (v) => _run((r) => r.set(widget.familyId, widget.childId, safe: web.safe, allowListOnly: v)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: HallySpace.md),
                if (web.allowListOnly) ...[
                  Text(l10n.childWebAllowed, style: theme.textTheme.titleSmall),
                  const SizedBox(height: HallySpace.xs),
                  list(true),
                ] else ...[
                  Text(l10n.childWebBlocked, style: theme.textTheme.titleSmall),
                  const SizedBox(height: HallySpace.xs),
                  list(false),
                ],
                const SizedBox(height: HallySpace.sm),
                Text(l10n.childWebNote, style: theme.textTheme.bodySmall),
              ],
            );
          },
        );
  }
}

class _SiteDialog extends StatefulWidget {
  const _SiteDialog({required this.allowed});

  final bool allowed;

  @override
  State<_SiteDialog> createState() => _SiteDialogState();
}

class _SiteDialogState extends State<_SiteDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.allowed ? l10n.childWebAddAllowed : l10n.childWebAdd),
      content: TextField(
        key: const Key('web.domain'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        autocorrect: false,
        decoration: InputDecoration(hintText: l10n.childWebAddHint),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(key: const Key('web.domain.save'), onPressed: () => Navigator.pop(context, _controller.text), child: Text(l10n.goalSave)),
      ],
    );
  }
}
