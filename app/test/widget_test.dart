import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:office_control/api.dart';
import 'package:office_control/main.dart';

void main() {
  test('HubState parses a backend snapshot', () {
    final s = HubState.fromJson({
      'nodes': [
        {
          'id': 'sim',
          'status': 'online',
          'relays': {'1': true, '2': false},
          'temp': 26.4,
          'hum': 61,
          'motion': true,
        }
      ],
      'mqtt_connected': true,
      'automation_enabled': true,
      'auto_off_minutes': 2,
    });
    expect(s.mqttConnected, isTrue);
    expect(s.autoOffMinutes, 2.0);
    final n = s.nodes.single;
    expect(n.online, isTrue);
    expect(n.relays, {'1': true, '2': false});
    expect(n.hum, 61.0);
    expect(n.motion, isTrue);
  });

  test('Api strips a trailing slash from the server URL', () {
    final api = Api('http://192.168.1.11:8000/');
    expect(api.baseUrl, 'http://192.168.1.11:8000');
    api.dispose();
  });

  testWidgets('App starts and shows the connecting screen', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const OfficeApp());
    await tester.pump();

    expect(find.text('Office Control'), findsOneWidget);
    expect(find.byIcon(Icons.settings), findsOneWidget);
    expect(find.textContaining('Connecting to'), findsOneWidget);

    // Unmount so the API's retry timer is cancelled before the test ends.
    await tester.pumpWidget(const SizedBox());
  });
}
