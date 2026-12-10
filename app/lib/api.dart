import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

class NodeState {
  final String id;
  final String status;
  final Map<String, bool> relays;
  final double? temp;
  final double? hum;
  final bool motion;

  NodeState.fromJson(Map<String, dynamic> j)
      : id = j['id'],
        status = j['status'] ?? 'unknown',
        relays = (j['relays'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, v == true)),
        temp = (j['temp'] as num?)?.toDouble(),
        hum = (j['hum'] as num?)?.toDouble(),
        motion = j['motion'] == true;

  bool get online => status == 'online';
}

class HubState {
  final List<NodeState> nodes;
  final bool mqttConnected;
  final bool automationEnabled;
  final double autoOffMinutes;

  HubState.fromJson(Map<String, dynamic> j)
      : nodes = (j['nodes'] as List).map((n) => NodeState.fromJson(n)).toList(),
        mqttConnected = j['mqtt_connected'] == true,
        automationEnabled = j['automation_enabled'] == true,
        autoOffMinutes = (j['auto_off_minutes'] as num?)?.toDouble() ?? 0;
}

/// Talks to the FastAPI backend: REST for commands, WebSocket for live state.
class Api {
  final String baseUrl; // e.g. http://192.168.1.10:8000
  WebSocketChannel? _ws;
  Timer? _retry;
  bool _disposed = false;
  final _states = StreamController<HubState>.broadcast();
  final _connected = StreamController<bool>.broadcast();

  Api(String url) : baseUrl = url.replaceFirst(RegExp(r'/+$'), '');

  Stream<HubState> get states => _states.stream;
  Stream<bool> get connected => _connected.stream;

  void connect() {
    final wsUrl = Uri.parse('${baseUrl.replaceFirst(RegExp(r'^http'), 'ws')}/ws');
    try {
      _ws = WebSocketChannel.connect(wsUrl);
      _ws!.ready.then((_) => _connected.add(true)).catchError((_) => _scheduleRetry());
      _ws!.stream.listen(
        (msg) => _disposed ? null : _states.add(HubState.fromJson(jsonDecode(msg))),
        onDone: _scheduleRetry,
        onError: (_) => _scheduleRetry(),
      );
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _scheduleRetry() {
    if (_disposed) return;
    _connected.add(false);
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), connect);
  }

  Future<void> setRelay(String node, String relay, bool on) async {
    final r = await http.post(
      Uri.parse('$baseUrl/devices/$node/relay/$relay'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'state': on ? 'ON' : 'OFF'}),
    );
    if (r.statusCode != 200) throw Exception('Error ${r.statusCode}: ${r.body}');
  }

  Future<void> setAutomation(bool enabled) async {
    await http.post(
      Uri.parse('$baseUrl/automation'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({'enabled': enabled}),
    );
  }

  void dispose() {
    _disposed = true;
    _retry?.cancel();
    _ws?.sink.close();
    _states.close();
    _connected.close();
  }
}
