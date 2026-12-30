import 'package:sentry_flutter/sentry_flutter.dart';

/// Crash reports carry only the code error (docs/logging.md): the exception type, stack trace and a masked message.
/// No user, no breadcrumbs (what the user did before), no tags. Mirrors the server's LogScrubber: link tokens in
/// paths (/s/, /i/, /invitations/, /ics/), e-mail addresses, phone numbers, ids (GUIDs) and coordinate pairs are
/// masked in what is left.
final _tokenSegment = RegExp(r'(/(?:s|i|invitations|ics))/[^/?#\s"]+', caseSensitive: false);
final _email = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}');
final _phone = RegExp(r'(?<![\w-])(?:\+\d{1,3}[\s-]?|0)\(?\d{3}\)?[\s-]?\d{3}[\s-]?\d{2}[\s-]?\d{2}(?![\w-])');
final _coordinates = RegExp(r'-?\d{1,3}\.\d{3,}\s*,\s*-?\d{1,3}\.\d{3,}');
final _id = RegExp(r'\b[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}\b');

const _safeHeaders = {'user-agent', 'accept', 'accept-language', 'content-type'};
const _safeTags = {'correlation_id'};

String maskPersonalData(String text) => text
    .replaceAllMapped(_tokenSegment, (m) => '${m[1]}/[token]')
    .replaceAll(_email, '[email]')
    .replaceAll(_phone, '[phone]')
    .replaceAll(_coordinates, '[location]')
    .replaceAll(_id, '[id]');

/// Scheme, host and path only, with link tokens masked: query strings can hold coordinates or keys.
String stripQuery(String url) {
  final cut = url.indexOf(RegExp(r'[?#]'));
  return maskPersonalData(cut < 0 ? url : url.substring(0, cut));
}

SentryEvent scrubEvent(SentryEvent event, Hint hint) {
  event.user = null;
  event.serverName = null;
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
  if (message != null) {
    // The template, when there is one, not the text with its values.
    event.message = SentryMessage(maskPersonalData(message.template ?? message.formatted));
  }
  for (final e in event.exceptions ?? const <SentryException>[]) {
    if (e.value != null) e.value = maskPersonalData(e.value!);
  }
  event.breadcrumbs = null;
  event.tags?.removeWhere((key, _) => !_safeTags.contains(key));
  return event;
}

/// No breadcrumbs at all: screens opened, taps and requests describe what the user did, not the code error.
Breadcrumb? dropBreadcrumb(Breadcrumb? crumb, Hint hint) => null;
