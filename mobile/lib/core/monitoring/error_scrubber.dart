import 'package:sentry_flutter/sentry_flutter.dart';

/// Keeps personal data and secrets out of crash reports (docs/logging.md). Mirrors the server's LogScrubber:
/// link tokens in paths (/s/, /i/, /invitations/, /ics/), e-mail addresses, phone numbers, plus coordinate
/// pairs, since some debug prints mention a location fix.
final _tokenSegment = RegExp(r'(/(?:s|i|invitations|ics))/[^/?#\s"]+', caseSensitive: false);
final _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');
final _phone = RegExp(r'(?<![\w-])(?:\+\d{1,3}[\s-]?|0)\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}(?![\w-])');
final _coordinates = RegExp(r'-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}');

const _safeHeaders = {'user-agent', 'accept', 'accept-language', 'content-type'};

String maskPersonalData(String text) => text
    .replaceAllMapped(_tokenSegment, (m) => '${m[1]}/[token]')
    .replaceAll(_email, '[email]')
    .replaceAll(_phone, '[phone]')
    .replaceAll(_coordinates, '[location]');

/// Scheme, host and path only, with link tokens masked: query strings can hold coordinates or keys.
String stripQuery(String url) {
  final cut = url.indexOf(RegExp(r'[?#]'));
  return maskPersonalData(cut < 0 ? url : url.substring(0, cut));
}

SentryEvent scrubEvent(SentryEvent event, Hint hint) {
  event.user = null;
  final request = event.request;
  if (request != null) {
    event.request = SentryRequest(
      url: request.url == null ? null : stripQuery(request.url!),
      method: request.method,
      headers: {
        for (final h in request.headers.entries)
          if (_safeHeaders.contains(h.key.toLowerCase())) h.key: h.value,
      },
    );
  }
  final message = event.message;
  if (message != null) message.formatted = maskPersonalData(message.formatted);
  for (final e in event.exceptions ?? const <SentryException>[]) {
    if (e.value != null) e.value = maskPersonalData(e.value!);
  }
  event.breadcrumbs = event.breadcrumbs?.map((b) => scrubBreadcrumb(b, hint)).whereType<Breadcrumb>().toList();
  return event;
}

Breadcrumb? scrubBreadcrumb(Breadcrumb? crumb, Hint hint) {
  if (crumb == null) return null;
  if (crumb.message != null) crumb.message = maskPersonalData(crumb.message!);
  final data = crumb.data;
  if (data != null) {
    crumb.data = {
      for (final kv in data.entries)
        kv.key: kv.value is String
            ? (kv.key == 'url' ? stripQuery(kv.value as String) : maskPersonalData(kv.value as String))
            : kv.value,
    };
  }
  return crumb;
}
