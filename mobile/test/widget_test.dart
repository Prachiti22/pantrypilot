import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pantrypilot_app/api.dart';
import 'package:pantrypilot_app/main.dart';
import 'package:pantrypilot_app/screens/pantry.dart';
import 'package:pantrypilot_app/screens/review.dart';
import 'package:pantrypilot_app/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A fake server: records every request and answers from [routes] ("METHOD /path" -> body).
class FakeServer {
  FakeServer(this.routes);

  final Map<String, Object?> routes;
  final requests = <http.Request>[];

  late final client = MockClient((request) async {
    requests.add(request);
    final key = '${request.method} ${request.url.path}';
    if (!routes.containsKey(key)) return http.Response(jsonEncode({'error': 'No route $key'}), 404);
    final answer = routes[key];
    if (answer is http.Response) return answer;
    return http.Response(jsonEncode(answer), 200, headers: {'content-type': 'application/json'});
  });

  http.Request last(String method, String path) =>
      requests.lastWhere((r) => r.method == method && r.url.path == path);
}

Map<String, Object?> signedInRoutes() => {
      'POST /api/auth/login': {
        'token': 'tok-123',
        'expiresAt': '2030-01-01T00:00:00Z',
        'user': {'id': 1, 'displayName': 'Demo User', 'email': 'demo@pantrypilot.local'}
      },
      'GET /api/core/users/1/households': [
        {'id': 7, 'name': 'Flat 4B', 'role': 'ADMIN', 'inviteCode': 'ABCD1234'}
      ],
      'GET /api/insights/households/7/analytics': {'savings': 12.5, 'wasteCost': 3.0},
      'GET /api/core/households/7/expiring': [
        {'lotId': 3, 'name': 'milk', 'quantity': 500, 'unit': 'ML', 'daysLeft': 1}
      ],
      'GET /api/insights/households/7/shopping-list': [
        {
          'name': 'egg',
          'unit': 'COUNT',
          'minimum': null,
          'available': 2,
          'needed': 12,
          'reason': 'PREDICTED_RUN_OUT',
          'runsOutOn': '2026-12-03'
        }
      ],
      'GET /api/insights/households/7/cook-now': [
        {
          'title': 'Scrambled eggs',
          'url': 'x',
          'servings': 1,
          'missing': [],
          'ingredients': [
            {'name': 'egg', 'quantity': 2, 'unit': 'COUNT'}
          ]
        }
      ],
      'GET /api/insights/households/7/notifications': [
        {'id': 1, 'kind': 'COOKED', 'message': 'Pat cooked Omelette.', 'at': '2026-12-01T08:00:00Z'}
      ],
      'GET /api/insights/households/7/predictions': [
        {'ingredientId': 5, 'name': 'egg', 'unit': 'COUNT', 'available': 2, 'dailyRate': 1.5, 'daysLeft': 1.3}
      ],
      'GET /api/core/households/7/pantry': [
        {'lotId': 3, 'name': 'milk', 'quantity': 500, 'unit': 'ML', 'location': 'FRIDGE', 'personal': false},
        {'lotId': 4, 'name': 'egg', 'quantity': 2, 'unit': 'COUNT', 'location': 'FRIDGE', 'personal': true},
      ],
      'POST /api/core/households/7/stock-in': {'txnId': 9, 'cost': 0, 'shortfalls': []},
      'GET /api/core/households/7/members': [
        {'userId': 1, 'displayName': 'Demo User', 'role': 'ADMIN'}
      ],
    };

Future<FakeServer> start(WidgetTester tester, {bool signedIn = false}) async {
  SharedPreferences.setMockInitialValues(signedIn
      ? {'token': 'tok-123', 'userId': 1, 'userName': 'Demo User', 'server': 'http://test'}
      : {});
  final server = FakeServer(signedInRoutes());
  final session = Session(Api('http://test', client: server.client), await SharedPreferences.getInstance());
  await tester.binding.setSurfaceSize(const Size(430, 932));
  await tester.pumpWidget(PantryPilotApp(session: session));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  testWidgets('signing in opens the household dashboard and sends the token', (tester) async {
    final server = await start(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'demo@pantrypilot.local');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'demo1234');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    expect(jsonDecode(server.last('POST', '/api/auth/login').body),
        {'email': 'demo@pantrypilot.local', 'password': 'demo1234'});
    expect(find.text('Flat 4B'), findsOneWidget);
    expect(find.text('\$12.50'), findsOneWidget);
    expect(find.text('Scrambled eggs'), findsOneWidget);
    expect(server.last('GET', '/api/insights/households/7/analytics').headers['Authorization'], 'Bearer tok-123');
  });

  testWidgets('a wrong password shows the server message', (tester) async {
    final server = await start(tester);
    server.routes['POST /api/auth/login'] = http.Response(jsonEncode({'error': 'Wrong email or password'}), 401);
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 'demo@pantrypilot.local');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'nope');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong email or password'), findsOneWidget);
  });

  testWidgets('the pantry filters by location and marks private items', (tester) async {
    await start(tester, signedIn: true);
    await tester.tap(find.text('Pantry'));
    await tester.pumpAndSettle();
    Finder inPantry(Finder f) => find.descendant(of: find.byType(PantryScreen), matching: f);
    expect(inPantry(find.text('milk')), findsOneWidget);
    expect(inPantry(find.textContaining('private')), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Freezer'));
    await tester.pumpAndSettle();
    expect(inPantry(find.text('milk')), findsNothing);
  });

  testWidgets('the shopping list explains a predicted run-out', (tester) async {
    await start(tester, signedIn: true);
    await tester.tap(find.text('List'));
    await tester.pumpAndSettle();
    expect(find.text('Runs out by 2026-12-03 at the current rate'), findsOneWidget);
    expect(find.text('buy 12'), findsOneWidget);
    expect(find.text('1.3 days'), findsOneWidget);
  });

  testWidgets('typing in food sends one stock-in line', (tester) async {
    final server = await start(tester, signedIn: true);
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Type it in'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Item'), 'rice');
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '2');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await tester.pumpAndSettle();

    final body = jsonDecode(server.last('POST', '/api/core/households/7/stock-in').body);
    expect(body['lines'][0]['name'], 'rice');
    expect(body['lines'][0]['quantity'], 2);
    expect(body['lines'][0]['personal'], false);
    expect(find.text('Added to the pantry'), findsOneWidget);
  });

  testWidgets('the house tab shows the invite code to an admin', (tester) async {
    await start(tester, signedIn: true);
    await tester.tap(find.text('House'));
    await tester.pumpAndSettle();
    expect(find.text('ABCD1234'), findsOneWidget);
    expect(find.text('Members of Flat 4B'), findsOneWidget);
  });

  testWidgets('a forgotten password is reset with the emailed code', (tester) async {
    final server = await start(tester);
    server.routes['POST /api/auth/password-reset'] = http.Response('', 202);
    server.routes['POST /api/auth/password-reset/confirm'] = http.Response('', 200);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'sam@example.org');
    await tester.tap(find.text('Send code'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Code'), 'ABCDE23456');
    await tester.enterText(find.widgetWithText(TextField, 'New password (8 or more characters)'), 'fresh password');
    await tester.tap(find.text('Set password'));
    await tester.pumpAndSettle();
    expect(jsonDecode(server.last('POST', '/api/auth/password-reset').body), {'email': 'sam@example.org'});
    expect(jsonDecode(server.last('POST', '/api/auth/password-reset/confirm').body),
        {'code': 'ABCDE23456', 'password': 'fresh password'});
    expect(find.text('Password changed. Sign in with the new one.'), findsOneWidget);
  });

  testWidgets('cooking a suggestion takes its ingredients out for the servings chosen', (tester) async {
    final server = await start(tester, signedIn: true);
    server.routes['POST /api/core/households/7/consume'] = {'txnId': 10, 'cost': 1, 'shortfalls': []};
    await tester.tap(find.text('Scrambled eggs'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Servings'), '3');
    await tester.pumpAndSettle();
    expect(find.text('egg  6'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Cook'));
    await tester.pumpAndSettle();

    final body = jsonDecode(server.last('POST', '/api/core/households/7/consume').body);
    expect(body['dishName'], 'Scrambled eggs');
    expect(body['servings'], 3);
    expect(body['lines'], [
      {'name': 'egg', 'quantity': 6, 'unit': 'COUNT'}
    ]);
  });

  testWidgets('confirming a proposal leaves out lines that are not in the catalog', (tester) async {
    final server = await start(tester, signedIn: true);
    server.routes['PUT /api/core/pending/5/lines'] = {};
    server.routes['POST /api/core/pending/5/confirm'] = {};
    final session = Session(Api('http://test', client: server.client), await SharedPreferences.getInstance());
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProposalScreen(session: session, proposal: {
          'id': 5,
          'change': {
            'direction': 'OUT',
            'dishName': 'Pancakes',
            'servings': 2,
            'lines': [
              {'rawText': '2 eggs', 'ingredientId': 1, 'quantity': 1, 'unit': 'COUNT', 'confidence': 0.9},
              {'rawText': '1 tbsp oil', 'ingredientId': null, 'quantity': 2.5, 'unit': 'ML', 'confidence': 0.2},
            ],
          },
        }),
      ),
    ));
    await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
    await tester.pumpAndSettle();

    final lines = jsonDecode(server.last('PUT', '/api/core/pending/5/lines').body)['lines'] as List;
    expect(lines.map((l) => l['rawText']), ['2 eggs']);
    expect(server.last('POST', '/api/core/pending/5/confirm').url.queryParameters['strict'], 'false');
  });
}
