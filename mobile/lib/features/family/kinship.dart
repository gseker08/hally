import 'package:flutter/material.dart';

import '../../core/design/tokens.dart';
import '../../l10n/gen/app_localizations.dart';
import 'family_repository.dart';

/// How a family elder ("Aile büyüğü") is related to the children, as the server names it.
const kinships = [
  'PaternalGrandmother',
  'MaternalGrandmother',
  'Grandfather',
  'MaternalAunt',
  'PaternalAunt',
  'PaternalUncle',
  'MaternalUncle',
  'Other',
];

/// "Babaanne", "Anneanne"…; unknown values read as "Diğer".
String kinshipLabel(AppLocalizations l10n, String? kinship) => switch (kinship) {
      'PaternalGrandmother' => l10n.kinshipPaternalGrandmother,
      'MaternalGrandmother' => l10n.kinshipMaternalGrandmother,
      'Grandfather' => l10n.kinshipGrandfather,
      'MaternalAunt' => l10n.kinshipMaternalAunt,
      'PaternalAunt' => l10n.kinshipPaternalAunt,
      'PaternalUncle' => l10n.kinshipPaternalUncle,
      'MaternalUncle' => l10n.kinshipMaternalUncle,
      _ => l10n.kinshipOther,
    };

/// The pill next to a member's name: "Ebeveyn", "Bakıcı" or the elder's kinship ("Babaanne").
String memberRoleLabel(AppLocalizations l10n, FamilyMember m) =>
    m.isRelative ? kinshipLabel(l10n, m.kinship) : (m.isCaregiver ? l10n.roleCaregiver : l10n.roleParent);

/// Pink for parents, blue for caregivers, yellow for family elders.
Color memberRoleColor(FamilyMember m) => m.isRelative ? HallyColors.butter : (m.isCaregiver ? HallyColors.mist : HallyColors.powder);
