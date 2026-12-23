import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/design/theme.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/family/family_setup_screen.dart';
import 'package:hally/features/onboarding/trust_screen.dart';
import 'package:hally/features/onboarding/welcome_screen.dart';
import 'package:hally/l10n/gen/app_localizations.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('tr'), List<Override> overrides = const []}) => ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: buildHallyTheme(Brightness.light),
        locale: locale,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: child,
      ),
    );

class _RecordingFamilyRepository implements FamilyRepository {
  final created = <String>[];

  @override
  Future<FamilyDetails> create(String name, String timeZoneId) async {
    created.add('$name|$timeZoneId');
    return FamilyDetails(id: 'f1', name: name, timeZoneId: timeZoneId, members: const []);
  }

  @override
  Future<FamilyDetails> update(String familyId, {required String name, required String timeZoneId}) => throw UnimplementedError();
  @override
  Future<String> accept(String token) => throw UnimplementedError();
  @override
  Future<FamilyDetails> get(String familyId) => throw UnimplementedError();
  @override
  Future<Invitation> invite(String familyId, {CaregiverAccess? caregiver}) => throw UnimplementedError();
  @override
  Future<FamilyMember> setCaregiverAccess(String familyId, String userId, CaregiverAccess access) => throw UnimplementedError();
  @override
  Future<void> removeCaregiver(String familyId, String userId) => throw UnimplementedError();
  @override
  Future<InvitationPreview> preview(String token) => throw UnimplementedError();
  @override
  Future<ChildProfile> addChild(String familyId, {required String firstName, int? birthYear, String? color}) => throw UnimplementedError();
  @override
  Future<ChildProfile> updateChild(String familyId, String childId, {required String firstName, int? birthYear, required String color}) =>
      throw UnimplementedError();
  @override
  Future<void> deleteChild(String familyId, String childId) => throw UnimplementedError();
  @override
  Future<ChildProfile> setChildPhoto(String familyId, String childId, Uint8List bytes) => throw UnimplementedError();
  @override
  Future<ChildProfile> deleteChildPhoto(String familyId, String childId) => throw UnimplementedError();
  @override
  Future<Uint8List> childPhoto(String photoUrl) => throw UnimplementedError();
  @override
  Future<String?> setFamilyPhoto(String familyId, Uint8List bytes) => throw UnimplementedError();
  @override
  Future<void> deleteFamilyPhoto(String familyId) => throw UnimplementedError();
  @override
  Future<String?> setMyPhoto(String familyId, Uint8List bytes) => throw UnimplementedError();
  @override
  Future<void> deleteMyPhoto(String familyId) => throw UnimplementedError();

  @override
  Future<void> setMyLook(String familyId, String? look) => throw UnimplementedError();

  @override
  Future<String?> setMemberPhoto(String familyId, String userId, Uint8List bytes) => throw UnimplementedError();

  @override
  Future<void> deleteMemberPhoto(String familyId, String userId) => throw UnimplementedError();

  @override
  Future<void> setChildLook(String familyId, String childId, String? look) => throw UnimplementedError();
}

void main() {
  testWidgets('welcome is Turkish by default', (tester) async {
    await tester.pumpWidget(_wrap(const WelcomeScreen()));
    expect(find.text('Başlayalım'), findsOneWidget);
    expect(find.text('Çek, söyle, Hally halletsin.'), findsOneWidget);
  });

  testWidgets('welcome is localized to English', (tester) async {
    await tester.pumpWidget(_wrap(const WelcomeScreen(), locale: const Locale('en')));
    expect(find.text("Let's start"), findsOneWidget);
    expect(find.text('Snap it. Say it. Hally handles it.'), findsOneWidget);
  });

  testWidgets('trust screen lists the approval-first promise', (tester) async {
    await tester.pumpWidget(_wrap(const TrustScreen()));
    expect(find.text('Senin onayın olmadan hiçbir şey yapmam'), findsOneWidget);
    expect(find.byKey(const Key('trust.continue')), findsOneWidget);
  });

  testWidgets('family setup requires a name and defaults to Istanbul', (tester) async {
    final repo = _RecordingFamilyRepository();
    await tester.pumpWidget(_wrap(const FamilySetupScreen(), overrides: [familyRepositoryProvider.overrideWithValue(repo)]));

    await tester.tap(find.byKey(const Key('familySetup.create')));
    await tester.pump();
    expect(find.text('Aile adı gerekli'), findsOneWidget);
    expect(repo.created, isEmpty);
    expect(find.text('Saat dilimi: Europe/Istanbul'), findsOneWidget);
  });
}
