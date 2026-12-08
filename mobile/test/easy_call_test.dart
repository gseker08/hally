import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/api/api_client.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/calls/call_controller.dart';
import 'package:hally/features/calls/calls_repository.dart';
import 'package:hally/features/easy_mode/easy_call.dart';
import 'package:hally/features/easy_mode/easy_voice_parser.dart';
import 'package:hally/features/messages/chat_realtime.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

class _Calls implements CallsApi {
  final started = <(String, bool)>[];

  @override
  Future<CallJoin> start(String to, {bool video = true}) async {
    started.add((to, video));
    throw ApiException(503, 'call.unavailable', 'no media server in tests');
  }

  @override
  Future<List<CallInfo>> open() async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
        body: Center(
          child: TextButton(key: const Key('open'), onPressed: () => showEasyCallChoice(context, ref, to: 'u2', name: 'Ayşe'), child: const Text('Ara')),
        ),
      );
}

Widget _app(_Calls calls) => ProviderScope(
      overrides: [
        activeCallsApiProvider.overrideWithValue(calls),
        chatRealtimeProvider.overrideWithValue(NoChatRealtime()),
      ],
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: const Locale('tr'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const _Host(),
      ),
    );

void main() {
  const ayse = CallContact(to: 'u2', party: CallParty(identity: 'u2', name: 'Ayşe Şeker', kind: 'User'));

  test('"görüntülü ara" asks for a video call', () {
    final v = parseEasyCommand("Ayşe'yi görüntülü ara", 'tr', contacts: const [ayse]) as VoiceCall;
    expect(v.contact, ayse);
    expect(v.video, isTrue);
    expect((parseEasyCommand("Ayşe'yi ara", 'tr', contacts: const [ayse]) as VoiceCall).video, isFalse);
    expect((parseEasyCommand('video call Ayşe', 'en', contacts: const [ayse]) as VoiceCall).video, isTrue);
  });

  for (final (key, video) in [('easy.callVideo', true), ('easy.callVoice', false)]) {
    testWidgets('Kolay mod "Ara" → $key', (tester) async {
      final calls = _Calls();
      await tester.pumpWidget(_app(calls));
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('Ayşe nasıl aransın?'), findsOneWidget);
      await tester.tap(find.byKey(Key(key)));
      await tester.pumpAndSettle();
      expect(calls.started, [('u2', video)]);
    });
  }

  testWidgets('Kolay mod "Ara" → Vazgeç calls nobody', (tester) async {
    final calls = _Calls();
    await tester.pumpWidget(_app(calls));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('easy.callCancel')));
    await tester.pumpAndSettle();
    expect(calls.started, isEmpty);
    expect(find.byKey(const Key('easy.callVideo')), findsNothing);
  });
}
