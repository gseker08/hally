import 'package:flutter_test/flutter_test.dart';
import 'package:hally/core/monitoring/error_scrubber.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

void main() {
  test('link tokens, e-mails, phone numbers and locations are masked', () {
    expect(maskPersonalData('GET /ics/AbC123.ics failed'), 'GET /ics/[token] failed');
    expect(maskPersonalData('/api/v1/invitations/tok123/accept'), '/api/v1/invitations/[token]/accept');
    expect(maskPersonalData('/api/v1/families/1/invitations'), '/api/v1/families/1/invitations');
    expect(maskPersonalData('for ayse@example.com'), 'for [email]');
    expect(maskPersonalData('call +90 532 123 45 67'), 'call [phone]');
    expect(maskPersonalData('fix 41.01234, 28.97654 lost'), 'fix [location] lost');
    expect(maskPersonalData('push: device registration failed (503)'), 'push: device registration failed (503)');
  });

  test('events lose the user, query strings and private headers', () {
    final event = SentryEvent(
      user: SentryUser(id: 'u1', email: 'a@b.co'),
      message: SentryMessage('Failed for a@b.co'),
      request: SentryRequest(
        url: 'https://api.hally.app/s/AbC/tasks?token=x',
        method: 'GET',
        headers: {'Authorization': 'Bearer x', 'User-Agent': 'Hally/1.0'},
      ),
      exceptions: [SentryException(type: 'DioException', value: 'GET https://api.hally.app/i/SECRET 404')],
      breadcrumbs: [Breadcrumb(message: 'location: report failed (41.01234, 28.97654)')],
    );

    final scrubbed = scrubEvent(event, Hint());

    expect(scrubbed.user, isNull);
    expect(scrubbed.message!.formatted, 'Failed for [email]');
    expect(scrubbed.request!.url, 'https://api.hally.app/s/[token]/tasks');
    expect(scrubbed.request!.headers.keys, ['User-Agent']);
    expect(scrubbed.exceptions!.single.value, 'GET https://api.hally.app/i/[token] 404');
    expect(scrubbed.breadcrumbs!.single.message, 'location: report failed ([location])');
  });

  test('http breadcrumbs keep only scheme, host and path', () {
    final crumb = Breadcrumb(
      type: 'http',
      data: {'url': 'https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=41.0&lon=29.0', 'status_code': 200},
    );
    final clean = scrubBreadcrumb(crumb, Hint())!;
    expect(clean.data!['url'], 'https://api.met.no/weatherapi/locationforecast/2.0/compact');
    expect(clean.data!['status_code'], 200);
  });
}
