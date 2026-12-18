import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hally/core/auth/auth_repository.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/assistant/voice_input.dart';
import 'package:hally/features/billing/billing_repository.dart';
import 'package:hally/features/capture/capture_models.dart';
import 'package:hally/features/capture/capture_repository.dart';
import 'package:hally/features/capture/capture_studio.dart';
import 'package:hally/features/capture/document_camera.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/privacy/ai_consent.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Voice implements VoiceInput {
  bool ready = true;
  void Function(String)? _onText;
  void Function(String)? _onDone;

  void say(String w) => _onText?.call(w);

  @override
  Future<bool> ensureReady() async => ready;

  @override
  Future<void> listen({required String localeId, required void Function(String words) onText, required void Function(String words) onDone}) async {
    _onText = onText;
    _onDone = onDone;
  }

  @override
  Future<void> stop() async {
    final done = _onDone;
    _onDone = null;
    done?.call('Yarın veli toplantısı var, kek pişir, ekmek al');
  }

  @override
  Future<void> cancel() async => _onDone = null;
}

class _Consent implements AiConsentStorage {
  @override
  Future<bool> read() async => true;

  @override
  Future<void> write(bool granted) async {}
}

class _Repo implements CaptureRepository {
  final sources = <String>[];

  @override
  Future<CaptureResult> captureText(String familyId, String text, {String source = 'Text'}) async {
    sources.add(source);
    Proposal p(String id, String kind) =>
        Proposal(id: id, kind: kind, status: 'Pending', source: source, payload: ProposalPayload(title: id));
    return CaptureResult(
        id: 'c1', status: 'Done', failureCode: null, duplicatesSkipped: 0, proposals: [p('a', 'CreateEvent'), p('b', 'CreateTask'), p('c', 'CreateTask')]);
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

const _me = Me(id: 'u1', displayName: 'Ayşe', locale: 'tr', families: [FamilyRef(id: 'f1', name: 'Yılmaz')]);

Entitlement _plan({required int used, bool selling = true}) => Entitlement(
      plan: 'Free',
      state: 'Free',
      willRenew: false,
      trialAvailable: true,
      purchasedByMe: false,
      sellingEnabled: selling,
      limits: const PlanLimits(maxAdults: 2, scansPerWeek: 3, scansPerMonth: 0, activeShareLinks: 3, remindersPerItem: 1),
      usage: Usage(adults: 1, scansThisWeek: used, scansThisMonth: used, activeShareLinks: 0),
    );

Widget _app({required _Voice voice, required _Repo repo, Entitlement? plan, CaptureMode mode = CaptureMode.voice, DocumentPhotoTaker? camera}) => ProviderScope(
      overrides: [
        if (camera != null) documentPhotoTakerProvider.overrideWithValue(camera),
        meProvider.overrideWith((ref) async => _me),
        voiceInputProvider.overrideWithValue(voice),
        captureRepositoryProvider.overrideWithValue(repo),
        aiConsentStorageProvider.overrideWithValue(_Consent()),
        entitlementProvider.overrideWith((ref) async => plan),
        catalogProvider.overrideWith((ref) => Future<Catalog>.error('offline')),
        familyProvider.overrideWith((ref, id) async => const FamilyDetails(id: 'f1', name: 'Yılmaz', timeZoneId: 'Europe/Istanbul', members: [])),
      ],
      child: MaterialApp.router(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: GoRouter(routes: [
          GoRoute(path: '/', builder: (_, __) => CaptureStudioScreen(initialMode: mode)),
          GoRoute(path: '/capture/review', builder: (_, __) => const Scaffold(body: Text('REVIEW'))),
        ]),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('opens on Söyle; hold to talk sends the words as a voice capture and shows what Hally found', (tester) async {
    _phone(tester);
    final voice = _Voice();
    final repo = _Repo();
    await tester.pumpWidget(_app(voice: voice, repo: repo));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('capture.mic')), findsOneWidget);
    expect(find.text('Hally önerir, sen onaylarsın. Hiçbir şey kendiliğinden kaydolmaz.'), findsOneWidget);

    final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('capture.mic'))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const Key('capture.listening')), findsOneWidget);
    voice.say('Yarın veli toplantısı');
    await tester.pump();
    expect(find.textContaining('Yarın veli toplantısı'), findsOneWidget);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(repo.sources, ['Voice']);
    expect(find.text('1 etkinlik'), findsOneWidget);
    expect(find.text('2 görev'), findsOneWidget);
    await tester.tap(find.byKey(const Key('capture.review')));
    await tester.pumpAndSettle();
    expect(find.text('REVIEW'), findsOneWidget);
  });

  testWidgets('no microphone: a warm note, no red', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(voice: _Voice()..ready = false, repo: _Repo()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('capture.mic')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('capture.voiceUnavailable')), findsOneWidget);
  });

  testWidgets('Fotoğraf shows the photo reads left', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(voice: _Voice(), repo: _Repo(), plan: _plan(used: 1)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('capture.mode.photo')));
    await tester.pumpAndSettle();
    expect(find.text('Bu hafta kalan fotoğraf okuma: 2/3'), findsOneWidget);
    expect(find.byKey(const Key('capture.quotaOut')), findsNothing);
  });

  testWidgets('Fotoğraf çek opens Hally\'s own camera (with the flash choice), not the phone\'s camera app', (tester) async {
    _phone(tester);
    var opened = 0;
    await tester.pumpWidget(_app(voice: _Voice(), repo: _Repo(), mode: CaptureMode.photo, camera: (_) async {
      opened++;
      return null;
    }));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('capture.camera')));
    await tester.pumpAndSettle();
    expect(opened, 1);
  });

  testWidgets('no camera permission: says where to allow it', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(
        voice: _Voice(), repo: _Repo(), mode: CaptureMode.photo, camera: (_) async => throw PlatformException(code: 'camera_access_denied')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('capture.camera')));
    await tester.pumpAndSettle();
    expect(find.textContaining('kamera ve fotoğraf iznini kontrol et'), findsOneWidget);
  });

  testWidgets('no photo reads left: orange card, camera and gallery closed', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(voice: _Voice(), repo: _Repo(), plan: _plan(used: 3), mode: CaptureMode.photo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('capture.quotaOut')), findsOneWidget);
    expect(find.textContaining('Bu haftaki 3 fotoğraf okuma hakkın bitti.', findRichText: true), findsOneWidget);
    final camera = tester.widget<InkWell>(find.descendant(of: find.byKey(const Key('capture.camera')), matching: find.byType(InkWell)));
    expect(camera.onTap, isNull);
  });

  testWidgets('free launch: no allowance line', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(voice: _Voice(), repo: _Repo(), plan: _plan(used: 3, selling: false), mode: CaptureMode.photo));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('capture.quota')), findsNothing);
    expect(find.byKey(const Key('capture.quotaOut')), findsNothing);
  });

  testWidgets('Yaz: "Hally anlasın" waits for text', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(voice: _Voice(), repo: _Repo(), mode: CaptureMode.text));
    await tester.pumpAndSettle();
    ButtonStyleButton submit() => tester.widget<ButtonStyleButton>(find.byKey(const Key('capture.textSubmit')));
    expect(find.byKey(const Key('capture.textSubmit')), findsOneWidget);
    expect(submit().onPressed, isNull);
    await tester.enterText(find.byKey(const Key('capture.textInput')), 'Cuma okul gezisi');
    await tester.pump();
    expect(submit().onPressed, isNotNull);
  });
}
