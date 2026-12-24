import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pharmacy_app/api_session.dart';
import 'package:pharmacy_app/core/alerts/alert_center.dart';
import 'package:pharmacy_app/screens/alerts_feed_screen.dart';
import 'package:pharmacy_app/screens/sales_report_screen.dart';
import 'package:pharmacy_app/utils/app_sounds.dart';

/// Bug report of December: sounds, one shared check, saved switches, alerts page.
void main() {
  final requests = <http.Request>[];
  late http.Response Function(http.Request) answer;
  late int sounds;

  http.Response ok(Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)), 200, headers: {'content-type': 'application/json; charset=utf-8'});

  T run<T>(T Function() body) => http.runWithClient(
    body,
    () => MockClient((request) async {
      requests.add(request);
      return answer(request);
    }),
  );

  setUp(() {
    requests.clear();
    sounds = 0;
    AlertCenter.instance.resetForTest();
    ApiSession.clear();
    ApiSession.accessToken = 't';
    ApiSession.user = {'_id': 'u1', 'role': 'SHOP_OWNER'};
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('pharmacy_app/alerts'),
      (call) async {
        if (call.method == 'playSound') sounds++;
        return null;
      },
    );
  });
  tearDown(ApiSession.clear);

  Map<String, dynamic> badge(int count, String at) => {
    'count': count,
    'actionCount': 1,
    'latest': {'_id': at, 'title': 'Bill created', 'message': 'm', 'createdAt': at},
  };

  testWidgets('screens on top of each other share one check', (tester) async {
    answer = (_) => ok(badge(3, '2026-12-01T10:00:00Z'));
    await run(() async {
      final center = AlertCenter.instance;
      center.attach();
      center.attach();
      center.attach();
      await tester.pump();
      expect(requests, hasLength(1));
      expect((center.unread, center.actions), (3, 1));
      await tester.pump(const Duration(seconds: 30));
      expect(requests, hasLength(2));
      center.detach();
      center.detach();
      center.detach();
      await tester.pump(const Duration(minutes: 2));
      expect(requests, hasLength(2));
    });
  });

  testWidgets('a sound only for an alert that is new', (tester) async {
    var at = '2026-12-01T10:00:00Z';
    var count = 3;
    answer = (_) => ok(badge(count, at));
    await run(() async {
      final center = AlertCenter.instance;
      await center.check(); // already there when the app opened
      await center.check();
      expect(sounds, 0);
      at = '2026-12-01T10:05:00Z'; // new, although the count went down
      count = 1;
      await center.check();
      expect(sounds, 1);
      await center.check();
      expect(sounds, 1);
      ApiSession.notificationSoundsEnabled = false;
      at = '2026-12-01T10:06:00Z';
      await center.check();
      AppSounds.playAlert();
      expect(sounds, 1);
    });
  });

  test('alert switches are saved on the account and return at sign-in', () async {
    answer = (_) => ok({});
    await run(() async {
      expect(await ApiSession.changeAlertSettings(kind: 'bills', kindOn: false), isTrue);
      expect(await ApiSession.changeAlertSettings(sounds: false), isTrue);
    });
    final saved = jsonDecode(requests.last.body)['notificationPrefs'];
    expect(saved, {'enabled': true, 'sounds': false, 'types': {'bills': false}});

    ApiSession.clear();
    expect(ApiSession.notificationSoundsEnabled, isTrue);
    ApiSession.updateFromResponse({'accessToken': 'x', 'user': {'_id': 'u1', 'notificationPrefs': saved}});
    expect(ApiSession.notificationSoundsEnabled, isFalse);
    expect(ApiSession.alertTypeOn('bills'), isFalse);
    expect(ApiSession.alertTypeOn('udhaar'), isTrue);
  });

  test('a switch goes back when the account refuses it', () async {
    answer = (_) => http.Response('{}', 500);
    await run(() async => expect(await ApiSession.changeAlertSettings(enabled: false), isFalse));
    expect(ApiSession.notificationsEnabled, isTrue);
  });

  Map<String, dynamic> alert(String id, {String type = 'BILL', String? link, String? linkId}) => {
    '_id': id, 'title': 'Title $id', 'message': 'Message $id', 'type': type, 'isRead': false,
    'createdAt': '2026-12-01T10:00:00Z', 'shopName': 'Main', 'linkType': link, 'linkId': linkId,
  };

  Future<void> open(WidgetTester tester) => tester.pumpWidget(MaterialApp(
    home: const AlertsFeedScreen(),
    onGenerateRoute: (s) => MaterialPageRoute(builder: (_) => Text('page ${s.name}')),
  ));

  testWidgets('tapping shows the alert with a button to its page', (tester) async {
    answer = (r) => ok({'items': [alert('a', type: 'LOW_STOCK', link: 'low_stock')], 'shops': [], 'hasMore': false});
    await run(() async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Title a'));
      await tester.pumpAndSettle();
      expect(find.text('Message a'), findsNWidgets(2));
      await tester.tap(find.text('Open low stock'));
      await tester.pumpAndSettle();
      expect(find.text('page /low-stock'), findsOneWidget);
    });
  });

  testWidgets('a refused "mark as read" stays unread and says so', (tester) async {
    answer = (r) => r.method == 'GET'
        ? ok({'items': [alert('a')], 'shops': [], 'hasMore': false})
        : http.Response('{}', 500);
    await run(() async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Mark as read'));
      await tester.pumpAndSettle();
      expect(find.text('Could not update notification'), findsOneWidget);
      expect(find.byTooltip('Mark as read'), findsOneWidget);
      await tester.tap(find.text('Mark all as read'));
      await tester.pumpAndSettle();
      expect(find.text('Could not mark notifications read'), findsOneWidget);
      expect(find.byTooltip('Mark as read'), findsOneWidget);
    });
    expect(sounds, 0);
  });

  testWidgets('older alerts load, shops filter, and alerts can be deleted', (tester) async {
    answer = (r) {
      final q = r.url.queryParameters;
      if (r.method == 'DELETE') return ok({'ok': true});
      if (r.url.path.endsWith('unread-count')) return ok(badge(0, '2026-12-01T10:00:00Z'));
      return ok({
        'items': [alert(q['before'] != null ? 'old' : q['storeId'] != null ? 'second' : 'new')],
        'shops': [{'_id': 's1', 'shopName': 'Main'}, {'_id': 's2', 'shopName': 'Branch'}],
        'hasMore': q.isEmpty,
      });
    };
    await run(() async {
      await open(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Load more'));
      await tester.pumpAndSettle();
      expect(find.text('Title new'), findsOneWidget);
      expect(find.text('Title old'), findsOneWidget);
      expect(find.text('Load more'), findsNothing);
      expect(requests.last.url.queryParameters['before'], 'new');

      await tester.tap(find.byTooltip('Delete').first);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Title new'), findsNothing);
      expect(requests.any((r) => r.method == 'DELETE' && r.url.path.endsWith('/new')), isTrue);

      await tester.tap(find.byKey(const Key('alert_shop_filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Branch').last);
      await tester.pumpAndSettle();
      expect(find.text('Title second'), findsOneWidget);
      expect(find.text('Title old'), findsNothing);
    });
  });

  test('every ticket, bill and old alert opens the right page', () {
    expect(AlertTarget.of(alert('a', link: 'bill', linkId: 'b1'))?.label, 'Open bill');
    expect(AlertTarget.of(alert('a', type: 'SUPPORT', link: 'ticket', linkId: 't'))?.label, 'Open ticket');
    expect(AlertTarget.of(alert('a', type: 'ISSUE'))?.label, 'Open tickets');
    expect(AlertTarget.of(alert('a', type: 'PAYMENT'))?.label, 'Open bills');
    expect(AlertTarget.of(alert('a', type: 'PROFILE')), isNull);
  });

  test('the sales graph axis ends on a whole even step', () {
    for (final (high, top, step) in [
      (1.0, 1.0, 1.0), (6000.0, 6000.0, 2000.0), (6840.0, 8000.0, 2000.0),
      (59695.0, 60000.0, 20000.0), (123456.0, 150000.0, 50000.0), (0.0, 1.0, 1.0),
    ]) {
      expect(niceAxis(high), (top: top, step: step), reason: '$high');
    }
  });
}
