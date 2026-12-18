import 'package:flutter/widgets.dart';

/// The app's language code ("tr", "en", "de", …) for code that formats text by hand.
String langOf(BuildContext context) => Localizations.localeOf(context).languageCode;

/// Short day/hour/minute units for durations such as "1 sa 05 dk", "1 h 05 min" or "1 Std. 05 Min.".
({String d, String h, String min}) durationUnits(String languageCode) => switch (languageCode) {
      'tr' => (d: 'gün', h: 'sa', min: 'dk'),
      'de' => (d: 'Tg.', h: 'Std.', min: 'Min.'),
      'ja' => (d: '日', h: '時間', min: '分'),
      'ko' => (d: '일', h: '시간', min: '분'),
      'zh' => (d: '天', h: '小时', min: '分钟'),
      'pt' => (d: 'd', h: 'h', min: 'min'),
      'hi' => (d: 'दिन', h: 'घं', min: 'मि'),
      'id' => (d: 'hr', h: 'j', min: 'mnt'),
      _ => (d: 'd', h: 'h', min: 'min'),
    };
