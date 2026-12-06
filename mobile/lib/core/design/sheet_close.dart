import 'package:flutter/material.dart';
import 'package:hally/core/design/icons.dart';

/// Adds a close (X) button to the top-right corner of a form bottom sheet, so leaving without saving never
/// depends on knowing the swipe-down gesture. Use it in a sheet's `builder`.
Widget withSheetClose(BuildContext context, Widget sheet) => Stack(
      children: [
        sheet,
        Positioned(
          top: 0,
          right: 4,
          child: IconButton(
            key: const Key('sheet.close'),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(HallyIcons.x),
          ),
        ),
      ],
    );
