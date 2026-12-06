import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/design/tokens.dart';
import '../family/family_photos.dart';
import '../family/family_repository.dart';

/// Who a task is assigned to (mother, father, a caregiver): their photo and first name in a small pill.
/// Renders nothing for unassigned tasks or a member who has left.
class AssigneeBadge extends ConsumerWidget {
  const AssigneeBadge({super.key, required this.familyId, required this.userId});

  final String familyId;
  final String? userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = userId;
    if (id == null) return const SizedBox.shrink();
    final member = ref.watch(familyProvider(familyId)).valueOrNull?.members.where((m) => m.userId == id).firstOrNull;
    if (member == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Container(
      key: Key('assignee.$id'),
      padding: const EdgeInsets.fromLTRB(2, 2, 8, 2),
      decoration: BoxDecoration(
        color: HallyColors.softOf(HallyColors.cherry, theme.brightness),
        borderRadius: BorderRadius.circular(HallyRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          MemberAvatar(name: member.displayName, photoUrl: member.photoUrl, size: 20),
          const SizedBox(width: 4),
          Text(member.displayName.trim().split(' ').first, style: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
