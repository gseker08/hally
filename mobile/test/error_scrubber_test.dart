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
    expect(maskPersonalData('/api/v1/families/0b6e3c1d-2f4a-5b6c-8d7e-9f0a1b2c3d4e/tasks'), '/api/v1/families/[id]/tasks');
  });

  test('events keep only the code error: no user, breadcrumbs, tags, query strings or private headers', () {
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
      tags: {'familyId': '0b6e3c1d-2f4a-5b6c-8d7e-9f0a1b2c3d4e', 'correlation_id': 'abc12345'},
      serverName: 'Ayşe phone',
    );

    final scrubbed = scrubEvent(event, Hint());

    expect(scrubbed.user, isNull);
    expect(scrubbed.message!.formatted, 'Failed for [email]');
    expect(scrubbed.request!.url, 'https://api.hally.app/s/[token]/tasks');
    expect(scrubbed.request!.headers.keys, ['User-Agent']);
    expect(scrubbed.exceptions!.single.value, 'GET https://api.hally.app/i/[token] 404');
    expect(scrubbed.breadcrumbs, isNull);
    expect(scrubbed.tags, {'correlation_id': 'abc12345'});
    expect(scrubbed.serverName, isNull);
  });

  test('a message keeps its template, not the values', () {
    final event = SentryEvent(message: SentryMessage('Reminder for Ayşe failed', template: 'Reminder for %s failed'));
    expect(scrubEvent(event, Hint()).message!.formatted, 'Reminder for %s failed');
  });

  test('breadcrumbs are dropped', () {
    expect(dropBreadcrumb(Breadcrumb(type: 'navigation', message: '/child/1'), Hint()), isNull);
  });
}
