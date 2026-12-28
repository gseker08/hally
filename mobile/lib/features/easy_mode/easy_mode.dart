import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/auth/token_storage.dart' show hallySecureStorage;
import '../../core/api/api_client.dart';
import '../../core/design/glow.dart';
import '../../core/design/tokens.dart';
import '../../core/design/widgets.dart';
import '../../l10n/gen/app_localizations.dart';
import '../calls/call_controller.dart';
import '../calls/calls_repository.dart';
import '../calls/kid_call.dart' show kidCallContactsProvider;
import '../child_mode/child_mode_repository.dart';
import '../child_mode/kid_screens.dart' show KidShell;
import '../child_mode/parent_exit.dart' show ParentExitGesture;
import '../elder/elder_care_repository.dart';
import '../measurements/measurements_repository.dart' show MeasurementKind;
import '../measurements/reading_input.dart';
import '../medications/medications_repository.dart' show DoseSlot;
import '../messages/kid_chats.dart' show kidChatListProvider;
import '../notifications/push.dart';
import '../location/location.dart' show childLocationProvider;
import '../location/location_screens.dart' show LocationReporterScope;
import 'easy_call.dart';
import 'easy_location.dart';
import 'easy_messages.dart';
import 'easy_mood.dart';
import 'easy_needs.dart';
import 'easy_voice.dart';
import 'package:hally/core/design/icons.dart';
import '../calls/callkit.dart';

/// One planned medicine on the Kolay mod home.
class EasyMedication {
  const EasyMedication({required this.id, required this.name, this.dose, required this.today});

  factory EasyMedication.fromJson(Map<String, dynamic> j) => EasyMedication(
        id: j['id'] as String,
        name: j['name'] as String,
        dose: j['dose'] as String?,
        today: [for (final s in (j['today'] as List? ?? const [])) DoseSlot.fromJson(Map<String, dynamic>.from(s as Map))],
      );

  final String id;
  final String name;
  final String? dose;
  final List<DoseSlot> today;

  /// The planned time to press "Aldım" for now: the first one not taken from three hours before to six hours after
  /// its time (the server's window), or null.
  DoseSlot? openSlot(DateTime now) {
    for (final s in today) {
      if (!s.given && now.isAfter(s.at.subtract(const Duration(hours: 3))) && !now.isAfter(s.at.add(lateWindow))) return s;
    }
    return null;
  }

  /// Past this, "Aldım" can no longer mark a planned time: the card says it was not taken and the family decides.
  static const lateWindow = Duration(hours: 6);

  /// The latest planned time today that was not marked and is too late for "Aldım".
  DoseSlot? lastMissed(DateTime now) => today.where((s) => !s.given && now.isAfter(s.at.add(lateWindow))).lastOrNull;

  /// The last dose taken today, for "Aldın · 08:05".
  DoseSlot? get lastTaken => today.where((s) => s.given).lastOrNull;
}

class EasyHome {
  const EasyHome(
      {required this.personId,
      required this.firstName,
      this.checkInBy,
      required this.checkedIn,
      required this.medications,
      this.help,
      this.consent = 'given',
      this.askedBy,
      this.mood,
      this.moodReasons,
      this.moodAt,
      this.relationOfUserId,
      this.paused = false});

  factory EasyHome.fromJson(Map<String, dynamic> j) => EasyHome(
        personId: j['personId'] as String,
        firstName: j['firstName'] as String,
        checkInBy: j['checkInBy'] as String?,
        checkedIn: j['checkedIn'] as bool? ?? false,
        medications: [for (final m in (j['medications'] as List? ?? const [])) EasyMedication.fromJson(Map<String, dynamic>.from(m as Map))],
        help: j['help'] == null ? null : HelpCall.fromJson(Map<String, dynamic>.from(j['help'] as Map)),
        consent: j['consent'] as String? ?? 'given',
        askedBy: j['askedBy'] as String?,
        mood: j['mood'] as String?,
        moodReasons: [for (final r in (j['moodReasons'] as List? ?? const [])) r as String],
        moodAt: j['moodAt'] == null ? null : DateTime.parse(j['moodAt'] as String).toLocal(),
        relationOfUserId: j['relationOfUserId'] as String?,
        paused: j['paused'] as bool? ?? false,
      );

  final String personId;
  final String firstName;
  final String? checkInBy;
  final bool checkedIn;
  final List<EasyMedication> medications;
  final HelpCall? help;

  /// Health consent: "pending" shows the question first; "declined" hides medicines and readings.
  final String consent;

  /// The family member who added them ("Ayşe ... takip etmek istiyor").
  final String? askedBy;

  /// Today's "Bugün nasılsın?": Good, Okay or Unwell; null before answering.
  final String? mood;
  final List<String>? moodReasons;
  final DateTime? moodAt;

  /// The family member they are related to: the first one "İyi değilim" offers to call.
  final String? relationOfUserId;

  /// The family paused Hally for them ("Ara ver"): reminders, İyiyim and Yardım are off until they turn it back on.
  final bool paused;
}

/// "Aldım" was not recorded. [code]: `elder.already_taken` (that time is already marked), `elder.no_slot` (no planned
/// time near now) or `elder.too_soon` (the family's spacing rule).
class AlreadyTakenException implements Exception {
  const AlreadyTakenException([this.code = 'elder.already_taken']);

  final String code;
}

/// What a relative's phone (Kolay mod) calls. A 401 means the family unpaired it.
abstract interface class EasyApi {
  Future<EasyHome> home();
  Future<void> checkIn();

  /// "Bugün nasılsın?" ([mood]: Good, Okay, Unwell; [reasons] after Unwell). Also today's check-in.
  Future<void> mood(String mood, List<String> reasons);

  /// Throws [AlreadyTakenException] when that time is already marked.
  Future<void> taken(String medicationId);

  /// Blood pressure ([value] / [value2]) with [pulse].
  Future<void> measureBloodPressure(int value, int value2, int? pulse);
  Future<HelpCall> help({double? latitude, double? longitude, double? accuracy, int? battery});

  /// The person's own answer to "Sağlık bilgileriniz tutulsun mu?".
  Future<void> answerConsent(bool accept);

  /// "İhtiyaçlarım": open, taken ("Mert getiriyor") and recently bought needs.
  Future<List<EasyNeed>> needs();

  /// "Bez, ekmek" (comma separated) for the family's shopping list; tells the siblings.
  Future<List<EasyNeed>> addNeed(String text, {bool neededToday = false, bool health = false});
}

class DioEasyApi implements EasyApi {
  DioEasyApi(this._sessions, {Dio? dio})
      : _dio = dio ?? Dio(hallyApiOptions()) {
    _dio.interceptors.add(QueuedInterceptorsWrapper(onRequest: (options, handler) async {
      final session = await _sessions.read();
      if (session != null) options.headers['X-Hally-Child'] = session.token;
      if (options.method == 'POST') options.headers.putIfAbsent('Idempotency-Key', () => const Uuid().v4());
      handler.next(options);
    }));
  }

  final ChildSessionStorage _sessions;
  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() fn) async {
    try {
      return await fn();
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await _sessions.clear();
        throw UnpairedException();
      }
      if (e.response?.statusCode == 409) {
        final data = e.response?.data;
        throw AlreadyTakenException(data is Map && data['code'] is String ? data['code'] as String : 'elder.already_taken');
      }
      throw ApiClient.toApiException(e);
    }
  }

  @override
  Future<EasyHome> home() => _call(() async => EasyHome.fromJson((await _dio.get<Map<String, dynamic>>('/api/v1/elder/home')).data!));

  @override
  Future<void> checkIn() => _call(() => _dio.post<void>('/api/v1/elder/checkin', data: const <String, Object?>{}));

  @override
  Future<void> mood(String mood, List<String> reasons) => _call(() => _dio.post<void>('/api/v1/elder/mood', data: {'mood': mood, 'reasons': reasons}));

  @override
  Future<void> taken(String medicationId) =>
      _call(() => _dio.post<void>('/api/v1/elder/medications/$medicationId/taken', data: const <String, Object?>{}));

  @override
  Future<void> measureBloodPressure(int value, int value2, int? pulse) =>
      _call(() => _dio.post<void>('/api/v1/elder/measurements', data: {'kind': 'BloodPressure', 'value': value, 'value2': value2, 'pulse': pulse}));

  @override
  Future<HelpCall> help({double? latitude, double? longitude, double? accuracy, int? battery}) => _call(() async {
        final res = await _dio.post<Map<String, dynamic>>('/api/v1/elder/help',
            data: {'latitude': latitude, 'longitude': longitude, 'accuracy': accuracy, 'battery': battery});
        return HelpCall.fromJson(res.data!);
      });

  @override
  Future<void> answerConsent(bool accept) => _call(() => _dio.post<void>('/api/v1/elder/consent', data: {'accept': accept, 'version': '2026-12-07'}));

  @override
  Future<List<EasyNeed>> needs() => _call(() async => [
        for (final n in (await _dio.get<List<dynamic>>('/api/v1/elder/needs')).data!) EasyNeed.fromJson(Map<String, dynamic>.from(n as Map)),
      ]);

  @override
  Future<List<EasyNeed>> addNeed(String text, {bool neededToday = false, bool health = false}) => _call(() async => [
        for (final n in (await _dio.post<List<dynamic>>('/api/v1/elder/needs', data: {'text': text, 'neededToday': neededToday, 'health': health})).data!)
          EasyNeed.fromJson(Map<String, dynamic>.from(n as Map)),
      ]);
}

final easyApiProvider = Provider<EasyApi>((ref) => DioEasyApi(ref.watch(childSessionStorageProvider)));

final easyHomeProvider = FutureProvider.autoDispose<EasyHome>((ref) async {
  try {
    return await ref.watch(easyApiProvider).home();
  } on UnpairedException {
    ref.invalidate(childSessionProvider);
    rethrow;
  }
});

/// Where the phone is and how full its battery is, for "Yardım". Never waits more than a few seconds: a help call
/// without a location is better than a late one.
typedef HelpLocator = Future<({double? lat, double? lng, double? accuracy, int? battery})> Function();

final helpLocatorProvider = Provider<HelpLocator>((ref) => () async {
      double? lat, lng, accuracy;
      int? battery;
      try {
        battery = await Battery().batteryLevel.timeout(const Duration(seconds: 2));
      } catch (_) {}
      try {
        final p = await Geolocator.checkPermission();
        if (p == LocationPermission.always || p == LocationPermission.whileInUse) {
          final pos = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.high))
              .timeout(const Duration(seconds: 8), onTimeout: () async => (await Geolocator.getLastKnownPosition())!);
          lat = pos.latitude;
          lng = pos.longitude;
          accuracy = pos.accuracy;
        }
      } catch (_) {}
      return (lat: lat, lng: lng, accuracy: accuracy, battery: battery);
    });

/// `/kid`: a child's phone opens child mode, a relative's phone opens Kolay mod.
class ChildOrEasyShell extends ConsumerWidget {
  const ChildOrEasyShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(childSessionProvider);
    return session.when(
      loading: () => const Scaffold(body: HallyLoading()),
      error: (_, __) => const KidShell(),
      data: (s) => s?.isEasy ?? false ? const EasyShell() : const KidShell(),
    );
  }
}

/// One message at a time: a new one replaces the last instead of waiting behind it.
void _say(ScaffoldMessengerState messenger, SnackBar bar) {
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(bar);
}

const _easyText = TextStyle(fontFamily: HallyFonts.body, fontWeight: FontWeight.w800);

/// Kolay mod: big text, few buttons. "İyiyim", "Aldım" for planned medicines, "Tansiyon yaz", call a family
/// member, and "Yardım" (held for three seconds). No lock, no limits: it is a grown-up's phone.
class EasyShell extends ConsumerStatefulWidget {
  const EasyShell({super.key});

  @override
  ConsumerState<EasyShell> createState() => _EasyShellState();
}

class _EasyShellState extends ConsumerState<EasyShell> with WidgetsBindingObserver {
  Timer? _poll;
  int _ticks = 0;
  bool _foreground = true;
  StreamSubscription<PushEvent>? _pushes;

  /// The help call this phone just sent; the screen shows "Ailene haber verildi" until it is closed.
  HelpCall? _sent;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Calls ring while the app is open, and "Güler ilgileniyor" shows without a push.
    _poll = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_foreground) return;
      ref.read(callControllerProvider.notifier).poll();
      if (_sent != null && !_sent!.handled) ref.invalidate(easyHomeProvider);
      // New messages, and the family asking to see the map, show on the home even when a push did not arrive.
      if (++_ticks % 6 == 0) {
        ref.invalidate(kidChatListProvider);
        ref.invalidate(childLocationProvider);
      }
    });
    unawaited(_setUp());
  }

  Future<void> _setUp() async {
    final push = ref.read(pushMessagingProvider);
    try {
      if (await push.init() && await push.requestPermission()) {
        _pushes ??= push.foreground.listen((e) {
          if (!mounted) return;
          // A family message: the home's message card turns cherry and counts it.
          if (e.data['kind'] == 'ChildMessage') {
            ref.invalidate(kidChatListProvider);
            return;
          }
          if (e.data['kind'] == 'NeedTaken') ref.invalidate(easyNeedsProvider);
          ref.invalidate(easyHomeProvider);
        });
        final token = await push.token();
        if (token != null) await ref.read(childCallsApiProvider).registerPushToken(token, voipToken: await IosCallKit.waitForToken());
      }
    } catch (_) {
      // Next start tries again.
    }
    try {
      // Asked once up front, so "Yardım" can send the location at once. Only once: Android reports "denied" again after
      // a "no", and asking on every start would nag the relative each time the phone opens Hally.
      const asked = 'hally.easy.locationAsked';
      if (await Geolocator.checkPermission() == LocationPermission.denied && await hallySecureStorage.read(key: asked) == null) {
        await hallySecureStorage.write(key: asked, value: '1');
        await Geolocator.requestPermission();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _poll?.cancel();
    _pushes?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      ref.invalidate(easyHomeProvider);
      ref.invalidate(kidChatListProvider);
    }
  }

  Future<void> _sendHelp() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    HapticFeedback.heavyImpact();
    try {
      final where = await ref.read(helpLocatorProvider)();
      final call = await ref.read(easyApiProvider).help(latitude: where.lat, longitude: where.lng, accuracy: where.accuracy, battery: where.battery);
      // A sound and a buzz so the person knows it went out, even without looking.
      unawaited(SystemSound.play(SystemSoundType.alert));
      HapticFeedback.vibrate();
      if (mounted) setState(() => _sent = call);
      ref.invalidate(easyHomeProvider);
    } on UnpairedException {
      ref.invalidate(childSessionProvider);
    } catch (_) {
      _say(messenger, SnackBar(duration: const Duration(seconds: 8), content: Text(l10n.easyHelpFailed, style: const TextStyle(fontSize: 18))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(easyHomeProvider);
    // Sends the position while the relative agreed to share it (and stops on pause, like the child phone).
    return LocationReporterScope(
      kid: true,
      child: MediaQuery(
        // Kolay mod reads large, but the phone's own larger text setting still counts on top.
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear((MediaQuery.textScalerOf(context).scale(1) * 1.15).clamp(1.15, 1.6))),
        child: home.when(
          loading: () => const Scaffold(body: HallyLoading()),
          error: (e, _) => Scaffold(body: HallyErrorState(error: e, onRetry: () => ref.invalidate(easyHomeProvider))),
          data: (h) {
            final sent = _sent;
            if (sent != null) {
              final live = h.help?.id == sent.id ? h.help! : sent;
              return EasyHelpSentView(help: live, onClose: () => setState(() => _sent = null));
            }
            if (h.paused) return const EasyPausedView();
            if (h.consent == 'pending') return EasyConsentView(home: h);
            return EasyHomeView(home: h, onHelp: _sendHelp);
          },
        ),
      ),
    );
  }
}

class EasyHomeView extends ConsumerWidget {
  const EasyHomeView({super.key, required this.home, required this.onHelp});

  final EasyHome home;
  final Future<void> Function() onHelp;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final now = DateTime.now();
    final contacts = ref.watch(kidCallContactsProvider).value ?? const <CallContact>[];
    final healthOff = home.consent == 'declined';
    final meds = [
      if (!healthOff)
        for (final m in home.medications)
          if (m.today.isNotEmpty) m,
    ];
    return Scaffold(
      body: Stack(children: [
        // "Sıcak ışık", kept very light here: Kolay mod is about contrast.
        const Positioned(top: 0, left: 0, right: 0, child: HallyTopGlow(height: 300)),
        SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(easyHomeProvider.future),
          child: ListView(
            key: const Key('easy.home'),
            padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.md, HallySpace.xl),
            children: [
              Text(DateFormat.MMMMEEEEd(Localizations.localeOf(context).toLanguageTag()).format(now),
                  key: const Key('easy.date'),
                  style: theme.textTheme.titleMedium?.copyWith(fontFamily: HallyFonts.body, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurfaceVariant)),
              Row(children: [
                Expanded(
                  // Holding the greeting for three seconds asks for the parents' PIN (leaving Kolay mod).
                  child: ParentExitGesture(
                      elder: true,
                      child: Text(l10n.easyHello(home.firstName), style: _easyText.copyWith(fontSize: 28, color: theme.colorScheme.onSurface))),
                ),
                Text(TimeOfDay.fromDateTime(now).format(context), style: theme.textTheme.titleLarge?.copyWith(fontFamily: HallyFonts.body, fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: HallySpace.md),
              // With health consent the day's "İyiyim" is a mood ("Bugün nasılsın?"); without it, the plain button.
              if (home.consent == 'given') EasyMoodCard(home: home) else _FineButton(home: home),
              const SizedBox(height: HallySpace.md),
              EasyVoiceButton(home: home, onHelp: onHelp),
              const SizedBox(height: HallySpace.md),
              const EasyLocationCard(ask: true),
              // New messages sit right under "İyiyim"; without any, "Mesajlar" waits below "Tansiyon yaz".
              const EasyMessagesSlot(top: true),
              for (final m in meds) Padding(padding: const EdgeInsets.only(bottom: HallySpace.sm + 2), child: _MedCard(med: m, now: now)),
              // "İhtiyacım var" like "Tansiyon yaz": one row, the last two needs and who brings them.
              const EasyNeedsRow(),
              const SizedBox(height: HallySpace.sm + 2),
              if (healthOff)
                _BigRow(
                  key: const Key('easy.consentOff'),
                  icon: HallyIcons.heartbeat,
                  color: HallyColors.mist,
                  title: l10n.easyConsentOff,
                  subtitle: l10n.easyConsentTurnOn,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => EasyConsentView(home: home, pop: true))),
                )
              else
                _BigRow(
                  key: const Key('easy.measure'),
                  icon: HallyIcons.heartbeat,
                  color: HallyColors.mist,
                  title: l10n.easyMeasure,
                  subtitle: l10n.easyMeasureBody,
                  onTap: () => showEasyMeasureSheet(context),
                ),
              if (!healthOff) ...[
                const SizedBox(height: HallySpace.sm + 2),
                _BigRow(
                  key: const Key('easy.newMed'),
                  icon: HallyIcons.pill,
                  color: HallyColors.powder,
                  title: l10n.easyNewMed,
                  subtitle: l10n.easyNewMedBody,
                  onTap: () => sendNewMedicinePhoto(context, ref),
                ),
              ],
              const EasyMessagesSlot(top: false),
              if (contacts.isNotEmpty) ...[
                const SizedBox(height: HallySpace.md),
                Text(l10n.easyFamily, style: _easyText.copyWith(fontSize: 22, color: theme.colorScheme.onSurface)),
                const SizedBox(height: HallySpace.sm),
                Row(children: [
                  for (final (i, c) in contacts.take(3).indexed) ...[
                    if (i > 0) const SizedBox(width: HallySpace.sm + 2),
                    Expanded(
                      child: DecoratedBox(
                        decoration: easyCardDecoration(theme),
                        child: Material(
                        type: MaterialType.transparency,
                        borderRadius: BorderRadius.circular(HallyRadius.lg),
                        child: InkWell(
                          key: Key('easy.call.${c.to}'),
                          borderRadius: BorderRadius.circular(HallyRadius.lg),
                          onTap: c.available ? () => showEasyCallChoice(context, ref, to: c.to, name: c.party.name.split(' ').first) : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: HallySpace.md, horizontal: 4),
                            child: Column(children: [
                              HallyAvatar(name: c.party.name, size: 64),
                              const SizedBox(height: HallySpace.sm),
                              // Three share the width: with large text "Babaanne" shrinks instead of becoming "Bab…".
                              SizedBox(
                                height: MediaQuery.textScalerOf(context).scale(20) * 1.4,
                                child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(c.party.name.split(' ').first,
                                    maxLines: 1,
                                    style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                                ),
                              ),
                              if (c.available) ...[
                                const SizedBox(height: HallySpace.xs + 2),
                                FittedBox(fit: BoxFit.scaleDown, child: _CallPill(label: l10n.easyCall)),
                              ],
                            ]),
                          ),
                        ),
                      ),
                      ),
                    ),
                  ],
                ]),
              ],
              const EasyLocationCard(ask: false),
              const SizedBox(height: HallySpace.lg),
              HelpHoldButton(onHelp: onHelp),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.easyHelpHint,
                  textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: HallyColors.readableOn(HallyColors.mist, b))),
            ],
          ),
        ),
        ),
      ]),
    );
  }
}

/// "Buna onay veriyor musunuz?": asked once on the relative's own phone before their health data is kept. "Hayır" tells
/// the parents and stops medicines and readings; the records are deleted after 7 days unless they say "Evet".
/// "Hally şu an kapalı": the family paused this profile. Nothing to do here; it comes back by itself.
class EasyPausedView extends ConsumerWidget {
  const EasyPausedView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(easyHomeProvider.future),
          child: ListView(
            key: const Key('easy.paused'),
            padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xl * 2, HallySpace.lg, HallySpace.xl),
            children: [
              const Center(child: HallyIconBadge(icon: HallyIcons.pause, color: HallyColors.mist, size: 88)),
              const SizedBox(height: HallySpace.lg),
              Text(l10n.easyPausedTitle, textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 30, color: theme.colorScheme.onSurface)),
              const SizedBox(height: HallySpace.md),
              Text(l10n.easyPausedBody,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(fontFamily: HallyFonts.body, height: 1.35, color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: HallySpace.xl),
              SizedBox(
                height: 64,
                child: OutlinedButton.icon(
                  key: const Key('easy.paused.refresh'),
                  onPressed: () => ref.invalidate(easyHomeProvider),
                  icon: const Icon(HallyIcons.arrowClockwise),
                  label: Text(l10n.easyPausedRefresh, style: _easyText.copyWith(fontSize: 22)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EasyConsentView extends ConsumerStatefulWidget {
  const EasyConsentView({super.key, required this.home, this.pop = false});

  final EasyHome home;

  /// Opened from the home ("Açmak istiyorum"): go back after answering.
  final bool pop;

  @override
  ConsumerState<EasyConsentView> createState() => _EasyConsentViewState();
}

class _EasyConsentViewState extends ConsumerState<EasyConsentView> {
  bool _busy = false;

  Future<void> _answer(bool accept) async {
    setState(() => _busy = true);
    try {
      await ref.read(easyApiProvider).answerConsent(accept);
      HapticFeedback.mediumImpact();
      ref.invalidate(easyHomeProvider);
      if (widget.pop && mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context).errorGeneric)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final asker = widget.home.askedBy?.split(' ').first;
    final body = theme.textTheme.titleLarge?.copyWith(fontFamily: HallyFonts.body, height: 1.35, color: theme.colorScheme.onSurface);
    return Scaffold(
      appBar: widget.pop ? AppBar() : null,
      body: SafeArea(
        child: SingleChildScrollView(
          key: const Key('easy.consent'),
          padding: const EdgeInsets.fromLTRB(HallySpace.lg, HallySpace.xl, HallySpace.lg, HallySpace.xl),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(child: Text('🍒', style: TextStyle(fontSize: 56))),
              const SizedBox(height: HallySpace.md),
              Text(l10n.easyConsentHello(widget.home.firstName),
                  textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 30, color: theme.colorScheme.onSurface)),
              const SizedBox(height: HallySpace.md),
              Text(asker == null ? l10n.easyConsentAskFamily : l10n.easyConsentAsk(asker), textAlign: TextAlign.center, style: body),
              const SizedBox(height: HallySpace.sm),
              Text(l10n.easyConsentWho, textAlign: TextAlign.center, style: body?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const SizedBox(height: HallySpace.lg),
              Text(l10n.easyConsentQuestion,
                  textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 24, color: theme.colorScheme.onSurface)),
              const SizedBox(height: HallySpace.lg),
              SizedBox(
                height: 72,
                child: FilledButton(
                  key: const Key('easy.consent.yes'),
                  onPressed: _busy ? null : () => _answer(true),
                  style: FilledButton.styleFrom(backgroundColor: HallyColors.sage),
                  child: Text(l10n.easyConsentYes, style: _easyText.copyWith(fontSize: 24)),
                ),
              ),
              const SizedBox(height: HallySpace.sm + 4),
              SizedBox(
                height: 64,
                child: OutlinedButton(
                  key: const Key('easy.consent.no'),
                  onPressed: _busy ? null : () => _answer(false),
                  child: Text(l10n.easyConsentNo, style: _easyText.copyWith(fontSize: 22)),
                ),
              ),
              const SizedBox(height: HallySpace.md),
              TextButton(
                key: const Key('easy.consent.more'),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: Text(l10n.easyConsentMore),
                    content: Text(l10n.easyConsentMoreBody, style: theme.textTheme.bodyLarge),
                    actions: [TextButton(onPressed: () => Navigator.pop(c), child: Text(l10n.healthConsentOk))],
                  ),
                ),
                child: Text(l10n.easyConsentMore, style: theme.textTheme.titleMedium),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FineButton extends ConsumerStatefulWidget {
  const _FineButton({required this.home});

  final EasyHome home;

  @override
  ConsumerState<_FineButton> createState() => _FineButtonState();
}

class _FineButtonState extends ConsumerState<_FineButton> {
  bool _busy = false;

  Future<void> _press() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(easyApiProvider).checkIn();
      HapticFeedback.mediumImpact();
      _say(messenger, SnackBar(content: Text(l10n.easyFineThanks, style: const TextStyle(fontSize: 18))));
      ref.invalidate(easyHomeProvider);
    } on UnpairedException {
      ref.invalidate(childSessionProvider);
    } catch (_) {
      _say(messenger, SnackBar(content: Text(l10n.errorGeneric)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final done = widget.home.checkedIn;
    final fg = done ? HallyColors.readableOn(HallyColors.sage, b) : theme.colorScheme.onPrimary;
    return Column(children: [
      Material(
        color: done ? HallyColors.softOf(HallyColors.sage, b) : HallyColors.accent(HallyColors.sage, b),
        borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
        child: InkWell(
          key: const Key('easy.fine'),
          borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
          onTap: _busy || done ? null : _press,
          child: SizedBox(
            height: 112,
            child: Center(
              child: _FitRow(children: [
                Icon(done ? HallyIcons.checkCircle : HallyIcons.smiley, size: 40, color: fg),
                const SizedBox(width: HallySpace.sm + 2),
                Text(l10n.easyFine, style: _easyText.copyWith(fontSize: 32, color: fg)),
              ]),
            ),
          ),
        ),
      ),
      const SizedBox(height: HallySpace.xs + 2),
      Text(
        done
            ? l10n.easyFineDone
            : widget.home.checkInBy == null
                ? l10n.easyFineHint
                : l10n.easyFineHintBy(widget.home.checkInBy!),
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
      ),
    ]);
  }
}

class _MedCard extends ConsumerStatefulWidget {
  const _MedCard({required this.med, required this.now});

  final EasyMedication med;
  final DateTime now;

  @override
  ConsumerState<_MedCard> createState() => _MedCardState();
}

class _MedCardState extends ConsumerState<_MedCard> {
  bool _busy = false;

  Future<void> _taken() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(easyApiProvider).taken(widget.med.id);
      HapticFeedback.mediumImpact();
      _say(messenger, SnackBar(content: Text(l10n.easyTakenThanks, style: const TextStyle(fontSize: 18))));
    } on AlreadyTakenException catch (e) {
      final text = switch (e.code) {
        'elder.no_slot' => l10n.easyNoSlot,
        'elder.too_soon' => l10n.easyTooSoon,
        _ => l10n.easyAlreadyTaken,
      };
      _say(messenger, SnackBar(content: Text(text, style: const TextStyle(fontSize: 18))));
    } on UnpairedException {
      ref.invalidate(childSessionProvider);
    } catch (_) {
      _say(messenger, SnackBar(content: Text(l10n.errorGeneric)));
    } finally {
      if (mounted) setState(() => _busy = false);
      ref.invalidate(easyHomeProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final m = widget.med;
    final open = m.openSlot(widget.now);
    final last = m.lastTaken;
    final next = m.today.where((s) => !s.given && !widget.now.isAfter(s.at.add(EasyMedication.lateWindow))).firstOrNull;
    final missed = m.lastMissed(widget.now);
    final when = open != null
        ? l10n.easyMedAt(open.time)
        : missed != null && (last == null || missed.at.isAfter(last.at))
            ? l10n.easyMedMissed(missed.time) + (next == null ? '' : ' · ${l10n.easyMedNext(next.time)}')
            : last != null
                ? l10n.easyTakenAt(TimeOfDay.fromDateTime(last.dose!.givenAt).format(context)) +
                    (next == null ? '' : ' · ${l10n.easyMedNext(next.time)}')
                : next == null
                    ? ''
                    : l10n.easyMedNext(next.time);
    final subtitle = [if (m.dose != null) m.dose!, if (when.isNotEmpty) when].join(' · ');
    final done = open == null && last != null;
    return Container(
      decoration: easyCardDecoration(theme, accent: open != null ? HallyColors.accent(HallyColors.cherry, b) : null),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(HallySpace.md, HallySpace.md, HallySpace.sm + 4, HallySpace.md),
        child: Row(children: [
          HallyIconBadge(icon: done ? HallyIcons.checkCircle : HallyIcons.pill, color: done ? HallyColors.sage : HallyColors.powder, size: 56),
          const SizedBox(width: HallySpace.sm + 4),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.name, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
              if (subtitle.isNotEmpty) Text(subtitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ]),
          ),
          if (open != null)
            FilledButton(
              key: Key('easy.taken.${m.id}'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size(104, 56), shape: const StadiumBorder(), textStyle: _easyText.copyWith(fontSize: 20)),
              onPressed: _busy ? null : _taken,
              child: Text(l10n.easyTaken),
            ),
        ]),
      ),
    );
  }
}

class _BigRow extends StatelessWidget {
  const _BigRow({super.key, required this.icon, required this.color, required this.title, required this.subtitle, required this.onTap});

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: easyCardDecoration(theme),
      child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(HallyRadius.lg),
      child: InkWell(
        borderRadius: BorderRadius.circular(HallyRadius.lg),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(HallySpace.md),
          child: Row(children: [
            HallyIconBadge(icon: icon, color: color, size: 56),
            const SizedBox(width: HallySpace.sm + 4),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: _easyText.copyWith(fontSize: 20, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                Text(subtitle, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const Icon(HallyIcons.caretRight, size: 32),
          ]),
        ),
      ),
      ),
    );
  }
}

/// Kolay mod cards in "Sıcak ışık": white (dark: surface) with a clearer border than elsewhere, and a soft shadow in
/// light mode. [accent] draws a stronger border, for a medicine that is due now.
BoxDecoration easyCardDecoration(ThemeData theme, {Color? accent}) {
  final b = theme.brightness;
  final dark = b == Brightness.dark;
  return BoxDecoration(
    color: theme.colorScheme.surface,
    borderRadius: BorderRadius.circular(HallyRadius.lg),
    border: Border.all(color: accent ?? (dark ? HallyColors.lineDark : HallyColors.line), width: accent == null ? 1.5 : 2.5),
    boxShadow: dark ? null : HallyShadows.soft(b),
  );
}

/// The small "Ara" pill under a family member's face.
class _CallPill extends StatelessWidget {
  const _CallPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    final ink = HallyColors.readableOn(HallyColors.sage, b);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: HallySpace.sm + 4, vertical: 6),
      decoration: BoxDecoration(color: HallyColors.softOf(HallyColors.sage, b), borderRadius: BorderRadius.circular(HallyRadius.pill)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(HallyIcons.phone, size: 20, color: ink),
        const SizedBox(width: 4),
        Text(label, style: _easyText.copyWith(fontSize: 18, fontWeight: FontWeight.w700, color: ink)),
      ]),
    );
  }
}

/// The icon and words of a big button; they shrink together when large text or a long language does not fit.
class _FitRow extends StatelessWidget {
  const _FitRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: HallySpace.md),
        child: FittedBox(fit: BoxFit.scaleDown, child: Row(mainAxisSize: MainAxisSize.min, children: children)),
      );
}

/// "Yardım": must be held for three seconds (a ring fills up), so a touch in a pocket never rings the family.
class HelpHoldButton extends StatefulWidget {
  const HelpHoldButton({super.key, required this.onHelp});

  static const hold = Duration(seconds: 3);

  final Future<void> Function() onHelp;

  @override
  State<HelpHoldButton> createState() => _HelpHoldButtonState();
}

class _HelpHoldButtonState extends State<HelpHoldButton> with SingleTickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(vsync: this, duration: HelpHoldButton.hold)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _fire();
    });
  bool _sending = false;

  Future<void> _fire() async {
    setState(() => _sending = true);
    try {
      await widget.onHelp();
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _fill.reset();
      }
    }
  }

  @override
  void dispose() {
    _fill.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final b = Theme.of(context).brightness;
    final bg = b == Brightness.dark ? HallyColors.cherryStrongDark : HallyColors.cherryStrong;
    final fg = b == Brightness.dark ? HallyColors.canvasDark : Colors.white;
    return GestureDetector(
      key: const Key('easy.help'),
      onTapDown: (_) {
        if (_sending) return;
        HapticFeedback.selectionClick();
        _fill.forward(from: 0);
      },
      onTapUp: (_) {
        if (!_fill.isCompleted) _fill.reverse();
      },
      onTapCancel: () {
        if (!_fill.isCompleted) _fill.reverse();
      },
      child: AnimatedBuilder(
        animation: _fill,
        builder: (context, _) => ClipRRect(
          borderRadius: BorderRadius.circular(HallyRadius.lg + 4),
          child: Stack(children: [
            Container(height: 104, color: bg),
            // The filling bar shows how long is left to hold.
            FractionallySizedBox(widthFactor: _fill.value, child: Container(height: 104, color: Colors.black.withValues(alpha: 0.22))),
            SizedBox(
              height: 104,
              child: Center(
                child: _sending
                    ? SizedBox(width: 36, height: 36, child: CircularProgressIndicator(color: fg, strokeWidth: 3))
                    : _FitRow(children: [
                        Icon(HallyIcons.siren, size: 40, color: fg),
                        const SizedBox(width: HallySpace.sm + 2),
                        Text(_fill.value > 0 ? l10n.easyHelpHolding : l10n.easyHelp, style: _easyText.copyWith(fontSize: 32, color: fg)),
                      ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// After "Yardım": the family was told; who is coming shows as soon as someone takes it. 112 is always one tap away.
class EasyHelpSentView extends StatelessWidget {
  const EasyHelpSentView({super.key, required this.help, required this.onClose});

  final HelpCall help;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final b = theme.brightness;
    final taken = help.handledByName;
    return Scaffold(
      key: const Key('easy.helpSent'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(HallySpace.lg),
          children: [
            const SizedBox(height: HallySpace.lg),
            Icon(taken == null ? HallyIcons.bellRinging : HallyIcons.personSimpleWalk, size: 72, color: HallyColors.accent(HallyColors.cherry, b)),
            const SizedBox(height: HallySpace.md),
            Text(taken == null ? l10n.easyHelpSent : l10n.easyHelpComing(taken),
                textAlign: TextAlign.center, style: _easyText.copyWith(fontSize: 30, color: theme.colorScheme.onSurface)),
            const SizedBox(height: HallySpace.sm),
            Text(taken == null ? l10n.easyHelpSentBody : l10n.easyHelpComingBody, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            if (!help.hasLocation) ...[
              const SizedBox(height: HallySpace.sm),
              Text(l10n.easyHelpNoLocation,
                  textAlign: TextAlign.center, style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
            const SizedBox(height: HallySpace.xl),
            FilledButton.icon(
              key: const Key('easy.112'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(64), backgroundColor: HallyColors.cherryStrong, foregroundColor: Colors.white, textStyle: _easyText.copyWith(fontSize: 19)),
              onPressed: () => launchUrl(Uri.parse('tel:112')),
              icon: const Icon(HallyIcons.phone, size: 28),
              label: Text(l10n.easyHelp112),
            ),
            const SizedBox(height: HallySpace.md),
            OutlinedButton(
              key: const Key('easy.helpClose'),
              style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56), textStyle: _easyText.copyWith(fontSize: 18, fontWeight: FontWeight.w700)),
              onPressed: onClose,
              child: Text(l10n.easyHelpBack),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showEasyMeasureSheet(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _EasyMeasureSheet(),
    );

/// "Tansiyon yaz": two big numbers and the pulse. Readings outside the family's range tell everyone.
class _EasyMeasureSheet extends ConsumerStatefulWidget {
  const _EasyMeasureSheet();

  @override
  ConsumerState<_EasyMeasureSheet> createState() => _EasyMeasureSheetState();
}

class _EasyMeasureSheetState extends ConsumerState<_EasyMeasureSheet> {
  final _big = TextEditingController();
  final _small = TextEditingController();
  final _pulse = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _big.dispose();
    _small.dispose();
    _pulse.dispose();
    super.dispose();
  }

  ReadingCheck get _check => ReadingCheck.check(MeasurementKind.bloodPressure, _big.text, _small.text, _pulse.text);

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final check = _check;
    if (!check.ok) {
      setState(() => _error = switch (check.problem!) {
            ReadingProblem.missing => l10n.easyMeasureMissing,
            ReadingProblem.outOfBounds => l10n.easyMeasureOutOfBounds,
            ReadingProblem.lowerNotBelow => l10n.easyMeasureInvalid,
            ReadingProblem.pulse => l10n.easyMeasurePulseInvalid,
          });
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(easyApiProvider).measureBloodPressure(check.value!.round(), check.value2!.round(), check.pulse);
      nav.pop();
      _say(messenger, SnackBar(content: Text(l10n.easyMeasureSaved, style: const TextStyle(fontSize: 18))));
    } catch (e) {
      if (mounted) {
        setState(() => _error = e is ApiException && e.code == 'measurement.value_invalid' ? l10n.easyMeasureOutOfBounds : l10n.easyMeasureFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    Widget field(Key key, TextEditingController c, String label, {bool decimal = true}) => Expanded(
          child: TextField(
            key: key,
            controller: c,
            keyboardType: decimal ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.number,
            inputFormatters: decimal
                ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')), LengthLimitingTextInputFormatter(4)]
                : [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
            textAlign: TextAlign.center,
            style: _easyText.copyWith(fontSize: 28),
            // Narrow side padding so "12,5" and "135" fit three across on a small phone.
            decoration: InputDecoration(labelText: label, contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 18)),
            onChanged: (_) => setState(() => _error = null),
          ),
        );
    final check = _check;
    // Show what will be stored, so "12" and "8" are visibly saved as 120/80.
    final helper = check.ok ? l10n.measureWillSave(check.label) : l10n.easyMeasureHint;
    return Padding(
      padding: EdgeInsets.fromLTRB(HallySpace.lg, 0, HallySpace.lg, MediaQuery.viewInsetsOf(context).bottom + HallySpace.lg),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l10n.easyMeasure, style: _easyText.copyWith(fontSize: 26, color: Theme.of(context).colorScheme.onSurface)),
        const SizedBox(height: HallySpace.md),
        EasyDictateButton(
          onReading: (big, small, pulse) => setState(() {
            if (big != null) _big.text = big;
            if (small != null) _small.text = small;
            if (pulse != null) _pulse.text = pulse;
            _error = null;
          }),
        ),
        const SizedBox(height: HallySpace.md + 4),
        Row(children: [
          field(const Key('easy.measure.big'), _big, l10n.easyMeasureBig),
          const SizedBox(width: HallySpace.sm + 4),
          field(const Key('easy.measure.small'), _small, l10n.easyMeasureSmall),
          const SizedBox(width: HallySpace.sm + 4),
          field(const Key('easy.measure.pulse'), _pulse, l10n.easyMeasurePulse, decimal: false),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: HallySpace.sm),
          child: _error != null
              ? Text(_error!, key: const Key('easy.measure.error'), style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 17))
              : Text(helper,
                  key: const Key('easy.measure.helper'),
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 17, fontWeight: check.ok ? FontWeight.w700 : null)),
        ),
        const SizedBox(height: HallySpace.lg),
        FilledButton(
          key: const Key('easy.measure.save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(60), textStyle: _easyText.copyWith(fontSize: 22)),
          onPressed: _busy ? null : _save,
          child: Text(l10n.easyMeasureSave),
        ),
      ]),
    );
  }
}
