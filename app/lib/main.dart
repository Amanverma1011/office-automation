import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';

void main() => runApp(const OfficeApp());

class OfficeApp extends StatelessWidget {
  const OfficeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Office Control',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      darkTheme: ThemeData(
          colorSchemeSeed: Colors.teal, useMaterial3: true, brightness: Brightness.dark),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Api? api;
  HubState? state;
  bool connected = false;
  String serverUrl = 'http://192.168.1.11:8000';

  // Friendly names for relays; edit to match what you wired.
  static const relayNames = {'1': 'Lights', '2': 'Fan'};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    serverUrl = prefs.getString('server') ?? serverUrl;
    _connect();
  }

  void _connect() {
    api?.dispose();
    final a = Api(serverUrl);
    a.states.listen((s) => setState(() => state = s));
    a.connected.listen((c) => setState(() => connected = c));
    a.connect();
    setState(() => api = a);
  }

  Future<void> _editServer() async {
    final ctrl = TextEditingController(text: serverUrl);
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Backend address'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(hintText: 'http://192.168.1.11:8000'),
          keyboardType: TextInputType.url,
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (result != null && result.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('server', result);
      serverUrl = result;
      _connect();
    }
  }

  Future<void> _toggle(String node, String relay, bool on) async {
    try {
      await api!.setRelay(node, relay, on);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  @override
  void dispose() {
    api?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = state;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Office Control'),
        actions: [
          Icon(Icons.circle, size: 12, color: connected && (s?.mqttConnected ?? false) ? Colors.green : Colors.red),
          IconButton(icon: const Icon(Icons.settings), onPressed: _editServer),
        ],
      ),
      body: s == null
          ? Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 16),
                Text('Connecting to $serverUrl'),
                TextButton(onPressed: _editServer, child: const Text('Change address')),
              ]),
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!s.mqttConnected)
                  const Card(
                    color: Colors.redAccent,
                    child: ListTile(title: Text('Backend cannot reach the MQTT broker')),
                  ),
                for (final n in s.nodes) _nodeCard(n),
                const SizedBox(height: 8),
                Card(
                  child: SwitchListTile(
                    title: const Text('Auto-off when room is empty'),
                    subtitle: Text('After ${s.autoOffMinutes.toStringAsFixed(1)} min with no motion'),
                    value: s.automationEnabled,
                    onChanged: (v) => api!.setAutomation(v),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _nodeCard(NodeState n) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('Node: ${n.id}', style: Theme.of(context).textTheme.titleMedium),
            const Spacer(),
            Chip(
              label: Text(n.online ? 'online' : n.status),
              backgroundColor: n.online ? Colors.green.withValues(alpha: .2) : Colors.red.withValues(alpha: .2),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            _stat(Icons.thermostat, n.temp == null ? '--' : '${n.temp!.toStringAsFixed(1)}°C'),
            _stat(Icons.water_drop, n.hum == null ? '--' : '${n.hum!.toStringAsFixed(0)}%'),
            _stat(n.motion ? Icons.directions_walk : Icons.person_off,
                n.motion ? 'Motion' : 'Empty',
                color: n.motion ? scheme.primary : null),
          ]),
          const Divider(height: 24),
          for (final e in (n.relays.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Icon(e.value ? Icons.lightbulb : Icons.lightbulb_outline,
                  color: e.value ? Colors.amber : null),
              title: Text(relayNames[e.key] ?? 'Relay ${e.key}'),
              value: e.value,
              onChanged: n.online ? (v) => _toggle(n.id, e.key, v) : null,
            ),
        ]),
      ),
    );
  }

  Widget _stat(IconData icon, String text, {Color? color}) => Expanded(
        child: Row(children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 6),
          Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600)),
        ]),
      );
}
