import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/session/app_session.dart';
import 'package:hally/features/easy_mode/easy_mode.dart';
import 'package:hally/features/elder/elder.dart';
import 'package:hally/features/family/family_repository.dart';
import 'package:hally/features/medications/medications_repository.dart';
import 'package:hally/features/medications/medications_screen.dart';
import 'package:hally/l10n/gen/app_localizations_tr.dart';

/// Fixes from the 2026-12-04 all-roles emulator test.
void main() {
  test('signing out or switching accounts starts the app over; signing in does not', () {
    expect(AppSession.needsRestart('anne', null), isTrue, reason: 'signed out');
    expect(AppSession.needsRestart('anne', 'bakici'), isTrue, reason: 'another person on the same phone');
    expect(AppSession.needsRestart(null, 'bakici'), isFalse, reason: 'first sign-in on a fresh start');
    expect(AppSession.needsRestart('anne', 'anne'), isFalse, reason: 'the same person reloaded');

    var restarts = 0;
    void count() => restarts++;
    AppSession.generation.addListener(count);
    AppSession.restart();
    AppSession.generation.removeListener(count);
    expect(restarts, 1);
  });

  group('Kolay mod "Aldım"', () {
    final now = DateTime(2026, 12, 4, 14, 7);
    EasyMedication med(List<DoseSlot> today) => EasyMedication(id: 'm', name: 'Beloc', today: today);

    test('a planned time is open from 3 hours before to 6 hours after, like the server', () {
      final m = med([DoseSlot(time: '08:30', at: DateTime(2026, 12, 4, 8, 30)), DoseSlot(time: '20:30', at: DateTime(2026, 12, 4, 20, 30))]);
      expect(m.openSlot(now)?.time, '08:30', reason: '5 h 37 min late is still in the window');
      expect(m.openSlot(DateTime(2026, 12, 4, 16))?.time, isNull, reason: 'neither 08:30 (7.5 h late) nor 20:30 (4.5 h early)');
      expect(m.openSlot(DateTime(2026, 12, 4, 18))?.time, '20:30');
    });

    test('a time more than 6 hours past shows as not marked instead of a button the server refuses', () {
      final m = med([DoseSlot(time: '08:00', at: DateTime(2026, 12, 4, 8)), DoseSlot(time: '20:30', at: DateTime(2026, 12, 4, 20, 30))]);
      expect(m.openSlot(now), isNull);
      expect(m.lastMissed(now)?.time, '08:00');
      expect(AppLocalizationsTr().easyMedMissed('08:00'), 'Saat 08:00 ilacı işaretlenmedi');
    });
  });

  test('fixed times give the spacing rule when none is picked', () {
    expect(intervalFromTimes(const []), isNull);
    expect(intervalFromTimes(const ['08:00', '20:30']), 11 * 60 + 30 - 180, reason: 'shortest gap 11.5 h less the 3 h early window');
    expect(intervalFromTimes(const ['09:00']), 21 * 60, reason: 'once a day');
    expect(intervalFromTimes(const ['08:00', '09:00']), 60, reason: 'at least an hour');
  });

  test('"Annem" is only the adder\'s mother; everyone else sees her name', () {
    final l10n = AppLocalizationsTr();
    const anneanne = ChildProfile(id: 'e', firstName: 'Ayten', kind: 'Elder', relation: 'MaternalGrandmother', relationOf: 'anne');
    final family = FamilyDetails(id: 'f', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: const [
      FamilyMember(userId: 'anne', displayName: 'Anne', role: 'Owner'),
      FamilyMember(userId: 'baba', displayName: 'Baba', role: 'Adult'),
    ], children: const [anneanne]);
    expect(elderName(l10n, family.forViewer('anne').elders.single), 'Anneannem');
    expect(elderName(l10n, family.forViewer('baba').elders.single), 'Ayten');

    // Added before the server kept who added her: the family's founder sees the relation.
    const legacy = ChildProfile(id: 'e', firstName: 'Ayten', kind: 'Elder', relation: 'Mother');
    final old = FamilyDetails(id: 'f', name: 'Şeker', timeZoneId: 'Europe/Istanbul', members: family.members, children: const [legacy]);
    expect(elderName(l10n, old.forViewer('anne').elders.single), 'Annem');
    expect(elderName(l10n, old.forViewer('baba').elders.single), 'Ayten');
  });
}
