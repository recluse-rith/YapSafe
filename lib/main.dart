import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'crypto/ys_crypto.dart';
import 'relay/relay_controller.dart';

void main() => runApp(const YapSafeApp());

class YapSafeApp extends StatelessWidget {
  const YapSafeApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YapSafe',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF00C896), brightness: Brightness.dark),
        scaffoldBackgroundColor: const Color(0xFF0E1116),
      ),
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
  final RelayController c = RelayController();
  bool loading = true;

  @override
  void initState() {
    super.initState();
    c.init().then((_) => setState(() => loading = false));
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (c.identity == null) return SetupScreen(c: c);
        return ChatScreen(c: c);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Setup screen (identity creation)
// ---------------------------------------------------------------------------
class SetupScreen extends StatefulWidget {
  final RelayController c;
  const SetupScreen({super.key, required this.c});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final idCtrl = TextEditingController(text: 'alice');
  bool busy = false;

  Future<void> _create() async {
    if (idCtrl.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      await widget.c.createIdentity(idCtrl.text);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Card(
            margin: const EdgeInsets.all(24),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('YapSafe',
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  const Text(
                      'End-to-end encrypted messaging. You are your key — no phone, no account.',
                      style: TextStyle(color: Colors.white70)),
                  const SizedBox(height: 20),
                  if (widget.c.storedIdentities.isNotEmpty) ...[
                    const Text('Choose an identity on this device',
                        style: TextStyle(color: Colors.white54, fontSize: 12)),
                    const SizedBox(height: 8),
                    ...widget.c.storedIdentities.keys.map((id) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            leading: const Icon(Icons.key,
                                color: Color(0xFF00C896)),
                            title: Text(id),
                            subtitle: const Text('Ed25519 identity'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => widget.c.selectIdentity(id),
                          ),
                        )),
                    const SizedBox(height: 16),
                    const Text('▸ or create a new identity',
                        style: TextStyle(color: Colors.white54, fontSize: 12)),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: idCtrl,
                    decoration: const InputDecoration(
                        labelText: 'New user ID', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: busy ? null : _create,
                    icon: const Icon(Icons.vpn_key),
                    label: const Text('Generate Ed25519 identity'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Chat screen
// ---------------------------------------------------------------------------
class ChatScreen extends StatefulWidget {
  final RelayController c;
  const ChatScreen({super.key, required this.c});
  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final serverCtrl = TextEditingController(text: 'localhost:7001');
  final peerCtrl = TextEditingController();
  final inputCtrl = TextEditingController();
  final scroll = ScrollController();
  int _area = 0;
  String? _askedReqId;

  RelayController get c => widget.c;

  void _maybeShowRequest() {
    final req = c.incomingRequest;
    if (req == null || _askedReqId == req.requestId) return;
    _askedReqId = req.requestId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showRequestDialog(req);
    });
  }

  void _showRequestDialog(IncomingRequest req) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Incoming connection request'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${req.from} wants to open a secure session.'),
            const SizedBox(height: 12),
            Row(children: [
              Icon(
                  req.peerVerified ? Icons.verified_user : Icons.warning_amber,
                  size: 16,
                  color: req.peerVerified
                      ? const Color(0xFF00C896)
                      : Colors.amber),
              const SizedBox(width: 6),
              Text(req.peerVerified
                  ? 'Identity verified'
                  : 'Not yet verified — compare the fingerprint'),
            ]),
            const SizedBox(height: 8),
            const Text('Fingerprint',
                style: TextStyle(fontSize: 12, color: Colors.white54)),
            SelectableText(req.fingerprint,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 15)),
            const SizedBox(height: 8),
            Text('Signature: ${req.signatureValid ? "valid" : "INVALID"}',
                style: TextStyle(
                    color: req.signatureValid ? Colors.white70 : Colors.redAccent,
                    fontSize: 12)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              c.rejectRequest();
              Navigator.pop(ctx);
            },
            child: const Text('Reject'),
          ),
          FilledButton(
            onPressed: () {
              c.acceptRequest();
              Navigator.pop(ctx);
            },
            child: const Text('Accept'),
          ),
        ],
      ),
    );
  }

  Future<void> _connect() async {
    try {
      await c.connect(server: serverCtrl.text, peer: peerCtrl.text);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Connection failed: $e')));
      }
    }
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    peerCtrl.text = c.suggestedPeer; // prefill the other identity if there is one
    c.addListener(_scrollDown);
    c.addListener(_maybeShowRequest);
  }

  @override
  void dispose() {
    c.removeListener(_scrollDown);
    c.removeListener(_maybeShowRequest);
    serverCtrl.dispose();
    peerCtrl.dispose();
    inputCtrl.dispose();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final secure = c.secure;
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('YapSafe · ${c.myId}'),
            Text(
              secure
                  ? '🔒 secure with ${c.peerId}'
                  : (c.connected ? 'connected, no session' : 'not connected'),
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Identity & contacts (QR)',
            icon: const Icon(Icons.qr_code_2),
            onPressed: () => _showIdentity(context),
          ),
          IconButton(
            tooltip: 'What the server sees',
            icon: const Icon(Icons.visibility),
            onPressed: () => _showServerView(context),
          ),
          IconButton(
            tooltip: 'Handshake visualization',
            icon: const Icon(Icons.route),
            onPressed: () => _showHandshake(context),
          ),
          IconButton(
            tooltip: 'Attack Lab',
            icon: const Icon(Icons.science),
            onPressed: () => _showAttackLab(context),
          ),
          IconButton(
            tooltip: 'Destroy session keys',
            icon: const Icon(Icons.lock_open, color: Colors.orangeAccent),
            onPressed: () => _confirmDestroy(context),
          ),
        ],
      ),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: _area,
            onDestinationSelected: (i) => setState(() => _area = i),
            labelType: NavigationRailLabelType.all,
            destinations: const [
              NavigationRailDestination(
                  icon: Icon(Icons.chat_bubble_outline),
                  selectedIcon: Icon(Icons.chat_bubble),
                  label: Text('Chat')),
              NavigationRailDestination(
                  icon: Icon(Icons.account_tree_outlined),
                  selectedIcon: Icon(Icons.account_tree),
                  label: Text('Explorer')),
              NavigationRailDestination(
                  icon: Icon(Icons.manage_search), label: Text('Inspector')),
              NavigationRailDestination(
                  icon: Icon(Icons.science_outlined),
                  selectedIcon: Icon(Icons.science),
                  label: Text('Lab')),
              NavigationRailDestination(
                  icon: Icon(Icons.school_outlined),
                  selectedIcon: Icon(Icons.school),
                  label: Text('Learn')),
            ],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: _areaBody(context, secure)),
        ],
      ),
    );
  }

  Widget _areaBody(BuildContext context, bool secure) {
    switch (_area) {
      case 1:
        return _explorerView(context);
      case 2:
        return _inspectorView(context);
      case 3:
        return _labView(context);
      case 4:
        return _learnView(context);
      default:
        return _chatColumn(context, secure);
    }
  }

  Widget _chatColumn(BuildContext context, bool secure) {
    return Column(
      children: [
        _connectionBar(secure),
        const Divider(height: 1),
        if (c.attackMode.isNotEmpty) _attackBanner(context),
        if (c.fetchingKey) _verifyBanner(context, fetching: true),
        if (c.needsVerification) _verifyBanner(context, fetching: false),
        if (c.awaitingApproval) _statusBanner(context,
            'Waiting for ${c.peerId} to approve the connection…', Colors.orange),
        if (c.approved && !secure)
          _statusBanner(context,
              'Approved — establishing secure session…', Colors.tealAccent),
        Expanded(
          child: c.messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      secure
                          ? 'Secure session ready — type below to chat.'
                          : 'How to start:\n'
                              '1. Both apps: Relay localhost:7001, set the other person\'s Peer ID, tap Connect.\n'
                              '2. Compare the fingerprint banner and tap "I verified" on both.\n'
                              '3. Approve the incoming connection request.\n'
                              '4. When it says "secure session", type a message here.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white38),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.all(12),
                  itemCount: c.messages.length,
                  itemBuilder: (context, i) => _bubble(context, c.messages[i]),
                ),
        ),
        if (secure) _composer(),
      ],
    );
  }

  Widget _statusBanner(BuildContext context, String text, Color color) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 12))),
      ]),
    );
  }

  // ---- Connection Explorer + Security dashboard ---------------------------
  Widget _explorerView(BuildContext context) {
    final evs = c.events;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Connection Explorer',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text(
            'Every entry below is a real protocol event emitted by the running client — not a simulation.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
        const SizedBox(height: 12),
        _dashboardCard(),
        const SizedBox(height: 16),
        if (evs.isEmpty)
          const Text('Connect to start the session and watch it here.',
              style: TextStyle(color: Colors.white38))
        else
          ...evs.reversed.map((e) => _eventTile(e)),
      ],
    );
  }

  Widget _dashboardCard() {
    Widget stat(String label, String value, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(label,
                style: const TextStyle(fontSize: 12, color: Colors.white60)),
            Text(value,
                style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: color ?? Colors.white)),
          ]),
        );
    final lifetime = c.sessionStartedAt == null
        ? '—'
        : '${DateTime.now().difference(c.sessionStartedAt!).inSeconds}s';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Security dashboard',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            stat('Connection', c.connected ? 'online' : 'offline'),
            stat('Contact verified', c.peerVerified ? 'yes' : 'no',
                color: c.peerVerified ? const Color(0xFF00C896) : Colors.amber),
            stat('Session approved', c.approved ? 'yes' : 'no'),
            stat('Secure session', c.secure ? 'active' : 'inactive',
                color: c.secure ? const Color(0xFF00C896) : Colors.white54),
            stat('Key exchange', 'X25519'),
            stat('Key derivation', 'HKDF-SHA256'),
            stat('Encryption', 'AES-256-GCM'),
            stat('Session lifetime', lifetime),
            const Divider(height: 16),
            stat('Messages encrypted', '${c.messagesEncrypted}'),
            stat('Messages decrypted', '${c.messagesDecrypted}'),
            stat('Replays rejected', '${c.replayRejected}',
                color: c.replayRejected > 0 ? Colors.orangeAccent : null),
            stat('Auth failures', '${c.authFailures}',
                color: c.authFailures > 0 ? Colors.redAccent : null),
            stat('Handshakes rejected', '${c.handshakesRejected}'),
            stat('Requests rejected', '${c.requestsRejected}'),
            if (c.handshakeVerifiedFingerprint != null)
              stat('Verified fingerprint', c.handshakeVerifiedFingerprint!),
          ],
        ),
      ),
    );
  }

  Widget _eventTile(CryptoEvent e) {
    final color = e.ok == null
        ? Colors.white54
        : (e.ok! ? const Color(0xFF00C896) : Colors.redAccent);
    final icon = e.ok == null
        ? Icons.circle_outlined
        : (e.ok! ? Icons.check_circle : Icons.error);
    final t =
        '${e.time.hour.toString().padLeft(2, '0')}:${e.time.minute.toString().padLeft(2, '0')}:${e.time.second.toString().padLeft(2, '0')}';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ExpansionTile(
        leading: Icon(icon, color: color, size: 20),
        title: Text(e.summary, style: const TextStyle(fontSize: 13)),
        subtitle: Text('${e.type} · ${e.phase} · $t',
            style: const TextStyle(fontSize: 10, color: Colors.white38)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (e.explain != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(e.explain!,
                  style: const TextStyle(fontSize: 12, color: Colors.white70)),
            ),
          ...e.data.entries.map((kv) => Text('${kv.key}: ${kv.value}',
              style: const TextStyle(
                  fontFamily: 'monospace', fontSize: 11, color: Colors.white54))),
        ],
      ),
    );
  }

  // ---- Message Inspector --------------------------------------------------
  Widget _inspectorView(BuildContext context) {
    final withIns = c.messages.where((m) => m.inspector != null).toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Message Inspector',
            style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text(
            'Select a message to see its real encryption lifecycle: seq, nonce, AAD, '
            'AES-256-GCM ciphertext and authentication tag. Base64/hex is encoding, not encryption.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
        const SizedBox(height: 12),
        if (withIns.isEmpty)
          const Text('Send or receive a message to inspect it.',
              style: TextStyle(color: Colors.white38))
        else
          ...withIns.reversed.map((m) => Card(
                child: ListTile(
                  leading: Icon(
                      m.kind == MsgKind.mine ? Icons.lock : Icons.lock_open,
                      color: const Color(0xFF00C896)),
                  title: Text(m.text,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                      'seq ${m.inspector!.seq} · ${m.inspector!.keyLabel} · ${m.inspector!.direction}',
                      style: const TextStyle(fontSize: 11)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _showInspector(context, m.inspector!),
                ),
              )),
      ],
    );
  }

  // ---- Security Lab -------------------------------------------------------
  Widget _labView(BuildContext context) {
    const modes = [
      ('', 'Off', 'Normal relay — no attack.'),
      ('tamper', 'Tamper', 'Flip a ciphertext bit → GCM tag check fails.'),
      ('replay', 'Replay', 'Deliver each message twice → sequence replay check fails.'),
      ('mitm', 'MITM', 'Swap the handshake ephemeral key → signature check fails.'),
    ];
    final observed = c.events
        .where((e) =>
            e.ok == false &&
            (e.type == 'REPLAY_REJECTED' ||
                e.type == 'AUTHENTICATION_FAILED' ||
                e.type == 'SIGNATURE_REJECTED' ||
                e.type == 'HANDSHAKE_REJECTED' ||
                e.type == 'CONNECTION_REJECTED' ||
                e.type == 'APPROVAL_REJECTED'))
        .toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Security Lab', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text(
            'Drive the relay into a hostile mode and watch the real client reject the attack. '
            'These toggles affect only this local relay session.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in modes)
            ChoiceChip(
              label: Text(m.$2),
              selected: c.attackMode == m.$1,
              onSelected: (_) => c.setAttack(m.$1),
            ),
        ]),
        const SizedBox(height: 8),
        Text(
            'Current relay mode: ${c.attackMode.isEmpty ? "off" : c.attackMode}',
            style: const TextStyle(fontSize: 12, color: Colors.white70)),
        const SizedBox(height: 16),
        Text('Observed results (real)',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        if (observed.isEmpty)
          const Text(
              'No attacks observed yet. Enable a mode, connect both clients, and send a message.',
              style: TextStyle(color: Colors.white38))
        else
          ...observed.reversed.take(30).map((e) => ListTile(
                dense: true,
                leading: const Icon(Icons.gpp_bad,
                    color: Colors.redAccent, size: 18),
                title: Text(e.summary, style: const TextStyle(fontSize: 13)),
                subtitle: Text([e.type, e.phase].join(' · '),
                    style: const TextStyle(fontSize: 10)),
              )),
        const SizedBox(height: 16),
        const Text(
            'Assessment: each rejected event above is a PASS (the mechanism held). If an attack '
            'succeeds under a documented threat, that is a FAIL and must be investigated.',
            style: TextStyle(fontSize: 12, color: Colors.white54)),
      ],
    );
  }

  // ---- Learn / Wireshark --------------------------------------------------
  Widget _learnView(BuildContext context) {
    final port = c.serverAddr.contains(':')
        ? c.serverAddr.split(':').last
        : '7001';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Learn & verify', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        const _LearnSection(
          title: 'Cryptographic algorithms',
          body:
              '• X25519 — ephemeral key exchange (forward secrecy).\n'
              '• Ed25519 — long-term identity signatures (authentication).\n'
              '• HKDF-SHA256 — derives two directional session keys.\n'
              '• AES-256-GCM — authenticated encryption (confidentiality + integrity).\n'
              '• Sequence numbers — replay protection (bound in the AAD).',
        ),
        const _LearnSection(
          title: 'Encoding is not encryption',
          body:
              'Base64 and hexadecimal only represent bytes as text. Seeing base64 of a real '
              'ciphertext does not reveal the message; seeing base64 of plaintext would. '
              'YapSafe never sends plaintext over the wire.',
        ),
        _LearnSection(
          title: 'Wireshark / packet capture (port $port)',
          body:
              'Capture the local relay traffic and confirm only ciphertext is on the wire.\n\n'
              'macOS:  sudo tcpdump -i lo0 -A tcp port $port\n'
              'Linux:  sudo tcpdump -i lo -A tcp port $port\n'
              'Windows: install Wireshark + Npcap, capture "Adapter for loopback traffic", filter tcp.port == $port\n\n'
              'Wireshark display filter: tcp.port == $port\n\n'
              'You will see JSON envelopes with base64 ciphertext, nonces, sequence numbers, '
              'public keys and signatures — but not the message text. Metadata (who/when/size) '
              'is still visible to the relay and observers; that is an acknowledged limitation.',
        ),
        const _LearnSection(
          title: 'What the relay can and cannot do',
          body:
              'The relay routes envelopes and pins the first key per name (TOFU). It cannot read '
              'messages or forge approvals, because messages are AES-GCM encrypted and approvals '
              'and handshakes are Ed25519-signed. It can still drop/deny traffic (DoS) and observe '
              'metadata.',
        ),
        const _LearnSection(
          title: 'Not production-grade',
          body:
              'This is an educational prototype. It is not audited, has no double-ratchet, no '
              'post-compromise security, and relies on out-of-band fingerprint verification. '
              'Do not treat it as equivalent to Signal.',
        ),
      ],
    );
  }

  Widget _connectionBar(bool secure) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: TextField(
              controller: serverCtrl,
              enabled: !c.connected,
              decoration: const InputDecoration(
                  labelText: 'Relay host:port',
                  isDense: true,
                  border: OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextField(
              controller: peerCtrl,
              enabled: !c.connected,
              decoration: InputDecoration(
                  labelText: 'Peer ID',
                  isDense: true,
                  helperText: c.connected ? 'connected to ${c.peerId}' : null,
                  border: const OutlineInputBorder()),
            ),
          ),
          const SizedBox(width: 8),
          if (c.connected)
            OutlinedButton.icon(
              onPressed: c.disconnect,
              icon: const Icon(Icons.link_off),
              label: const Text('Disconnect'),
            )
          else
            FilledButton.icon(
              onPressed: _connect,
              icon: const Icon(Icons.link),
              label: const Text('Connect'),
            ),
        ],
      ),
    );
  }

  Widget _attackBanner(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.15),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        const Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            'Relay ATTACK MODE: ${c.attackMode}. Messages are being corrupted / '
            'replayed, so the handshake and chat will fail. Open the Attack Lab '
            '(flask icon) and choose Off to chat normally.',
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        ),
        TextButton(onPressed: () => c.setAttack(''), child: const Text('Turn off')),
      ]),
    );
  }

  Widget _verifyBanner(BuildContext context, {required bool fetching}) {
    final fp = c.peerFingerprint ?? '';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.amber.withValues(alpha: 0.12),
        border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: fetching
          ? const Row(children: [
              SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              SizedBox(width: 12),
              Text('Fetching peer public key from the relay…'),
            ])
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.fingerprint, color: Colors.amber),
                  const SizedBox(width: 8),
                  Text('Verify "${c.peerId}" before chatting',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 8),
                const Text(
                    'Compare this fingerprint with the other person in person '
                    '(or over a channel you trust). If it matches, trust this key.',
                    style: TextStyle(fontSize: 12, color: Colors.white70)),
                const SizedBox(height: 8),
                SelectableText(fp,
                    style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 16,
                        letterSpacing: 1)),
                const SizedBox(height: 10),
                Row(children: [
                  FilledButton.icon(
                    onPressed: c.verifyPeer,
                    icon: const Icon(Icons.verified_user),
                    label: const Text("I verified — trust this key"),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: c.rejectPeer,
                    child: const Text('Reject'),
                  ),
                ]),
              ],
            ),
    );
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: inputCtrl,
                onSubmitted: (_) => _send(),
                decoration: const InputDecoration(
                    hintText: 'Type an encrypted message…',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
          ],
        ),
      ),
    );
  }

  void _send() {
    c.sendText(inputCtrl.text);
    inputCtrl.clear();
  }

  Widget _bubble(BuildContext context, ChatMessage m) {
    if (m.kind == MsgKind.system) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Center(
            child: Text(m.text,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.white38))),
      );
    }
    if (m.kind == MsgKind.error) {
      return Card(
        color: Colors.red.withValues(alpha: 0.15),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            const Icon(Icons.gpp_bad, color: Colors.redAccent, size: 18),
            const SizedBox(width: 8),
            Expanded(
                child: Text(m.text,
                    style: const TextStyle(color: Colors.redAccent, fontSize: 13))),
          ]),
        ),
      );
    }
    final mine = m.kind == MsgKind.mine;
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 460),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? const Color(0xFF0B6B57) : const Color(0xFF1D232C),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(m.text),
          if (m.inspector != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.shield, size: 12, color: Colors.white54),
                const SizedBox(width: 4),
                Text('seq ${m.inspector!.seq} · tap to inspect',
                    style: const TextStyle(fontSize: 10, color: Colors.white54)),
              ]),
            ),
        ],
      ),
    );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        onTap: m.inspector == null ? null : () => _showInspector(context, m.inspector!),
        borderRadius: BorderRadius.circular(14),
        child: bubble,
      ),
    );
  }

  // ---- Feature 1: Crypto Inspector -----------------------------------------
  void _showInspector(BuildContext context, MessageInspector ins) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.all(16),
          children: [
            Text('Crypto Inspector (${ins.direction})',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Row(children: [
              const Icon(Icons.verified_user, color: Color(0xFF00C896), size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                    ins.peerFingerprint.isEmpty
                        ? 'Authenticated by GCM tag'
                        : 'Signature verified against fingerprint: ${ins.peerFingerprint}',
                    style: const TextStyle(color: Color(0xFF00C896), fontSize: 12)),
              ),
            ]),
            const SizedBox(height: 16),
            _kv('Direction', ins.direction),
            _kv('Encryption key', ins.keyLabel),
            _kv('Sequence (seq)', '${ins.seq}'),
            _kv('Nonce (12 B)', hexSpaced(ins.nonce)),
            _kv('GCM auth tag (16 B)', hexSpaced(ins.tag)),
            _kv('AAD (lengths + from/to + seq)', hexSpaced(ins.aad)),
            _kv('Ciphertext (base64)', ins.ciphertextB64),
            const SizedBox(height: 12),
            const Text(
              'The relay only ever sees the nonce, tag and ciphertext above. '
              'The AAD binds who/whom (from/to) and the seq number, so tampering or reordering fails the GCM check.',
              style: TextStyle(fontSize: 12, color: Colors.white54),
            ),
          ],
        ),
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: const TextStyle(fontSize: 12, color: Colors.white54)),
            const SizedBox(height: 2),
            SelectableText(v,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          ],
        ),
      );

  // ---- Feature 3: What the server sees -------------------------------------
  void _showServerView(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.75,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.all(16),
          children: [
            Text('What the server sees',
                style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            const Text(
                'Raw JSON envelopes on the wire. Your typed text is never here — only base64 ciphertext, nonces, seq and public keys.',
                style: TextStyle(fontSize: 12, color: Colors.white54)),
            const SizedBox(height: 12),
            if (c.wireLog.isEmpty)
              const Text('No traffic yet. Connect and send a message.',
                  style: TextStyle(color: Colors.white38))
            else
              ...c.wireLog.map((l) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: const Color(0xFF161B22),
                        borderRadius: BorderRadius.circular(8)),
                    child: SelectableText(l,
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11)),
                  )),
          ],
        ),
      ),
    );
  }

  // ---- Feature 4: Handshake visualization ----------------------------------
  void _showHandshake(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Handshake · X25519 → HKDF'),
        content: SizedBox(
          width: 520,
          child: c.steps.isEmpty
              ? const Text('Connect to see the handshake steps.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: c.steps.length,
                  itemBuilder: (_, i) {
                    final s = c.steps[i];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CircleAvatar(
                              radius: 12,
                              backgroundColor: const Color(0xFF00C896),
                              child: Text('${i + 1}',
                                  style: const TextStyle(
                                      fontSize: 11, color: Colors.black))),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s.title,
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 2),
                                Text(s.detail,
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.white60)),
                                Text(
                                    '${s.time.hour.toString().padLeft(2, '0')}:${s.time.minute.toString().padLeft(2, '0')}:${s.time.second.toString().padLeft(2, '0')}',
                                    style: const TextStyle(
                                        fontSize: 10, color: Colors.white30)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
        ),
        actions: [
          if (c.handshakeVerifiedFingerprint != null)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.verified_user,
                    color: Color(0xFF00C896), size: 16),
                const SizedBox(width: 4),
                Text(c.handshakeVerifiedFingerprint!,
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF00C896))),
              ]),
            ),
          TextButton(
              onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ],
      ),
    );
  }

  // ---- Feature 2: Attack Lab ----------------------------------------------
  void _showAttackLab(BuildContext context) {
    const modes = [
      ('', 'Off', 'Normal relay'),
      ('tamper', 'Tamper', 'Flip a ciphertext bit → GCM tag fails'),
      ('replay', 'Replay', 'Deliver each message twice → seq replay check fails'),
      ('mitm', 'MITM', 'Swap the handshake ephemeral key → signature fails'),
    ];
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => AlertDialog(
          title: const Text('Attack Lab'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                    'Toggle the relay into a hostile mode and watch the client reject the attack in real time. Requires the relay to be running (it applies this live).',
                    style: TextStyle(fontSize: 12, color: Colors.white54)),
                const SizedBox(height: 16),
                ...modes.map((m) {
                  final selected = c.attackMode == m.$1;
                  return Card(
                    color: selected
                        ? const Color(0xFF00C896).withValues(alpha: 0.15)
                        : null,
                    child: ListTile(
                      leading: Icon(
                          selected ? Icons.radio_button_checked : Icons.radio_button_off,
                          color: selected ? const Color(0xFF00C896) : null),
                      title: Text(m.$2),
                      subtitle: Text(m.$3),
                      onTap: () {
                        c.setAttack(m.$1);
                        setSt(() {});
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ],
        ),
      ),
    );
  }

  // ---- Feature 5: Forward secrecy demo -------------------------------------
  void _confirmDestroy(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Destroy session keys'),
        content: const Text(
            'This drops the ephemeral session keys. Any ciphertext captured before now can no longer be decrypted — that is forward secrecy. The chat returns to "no session" until a new handshake.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              c.destroyKeys();
            },
            child: const Text('Destroy'),
          ),
        ],
      ),
    );
  }

  // ---- Feature 6: Identity / QR / contacts ---------------------------------
  void _showIdentity(BuildContext context) {
    final pub = c.identity!.publicKey;
    final addPeer = TextEditingController();
    final addKey = TextEditingController();
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.85,
          maxChildSize: 0.95,
          builder: (_, scroll) => ListView(
            controller: scroll,
            padding: const EdgeInsets.all(16),
            children: [
              Text('You are your key',
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text('ID: ${c.myId}',
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 12),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: Colors.white, borderRadius: BorderRadius.circular(12)),
                  child: QrImageView(data: b64(pub), size: 180),
                ),
              ),
              const SizedBox(height: 12),
              const Text('Fingerprint (compare in person)',
                  style: TextStyle(fontSize: 12, color: Colors.white54)),
              SelectableText(hexSpaced(pub.sublist(0, 16)),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 14)),
              const SizedBox(height: 4),
              Text(c.identity!.fingerprint,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              const SizedBox(height: 8),
              const Text('Public key (share so the peer can add you)',
                  style: TextStyle(fontSize: 12, color: Colors.white54)),
              Row(children: [
                Expanded(
                    child: SelectableText(b64(pub),
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12))),
                IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: b64(pub)));
                    ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Public key copied')));
                  },
                ),
              ]),
              const Divider(height: 32),
              Text('Trusted contacts',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (c.contacts.isEmpty)
                const Text('None yet. Add a peer below.',
                    style: TextStyle(color: Colors.white38)),
              ...c.contacts.entries.map((e) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.verified_user,
                        color: Color(0xFF00C896), size: 18),
                    title: Text(e.key),
                    subtitle: Text(hexSpaced(e.value.sublist(0, 16)),
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11)),
                  )),
              const Divider(height: 32),
              Text('Add a contact',
                  style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              TextField(
                controller: addPeer,
                decoration: const InputDecoration(
                    labelText: 'Peer ID', isDense: true, border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: addKey,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Peer public key (base64)',
                    isDense: true,
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                icon: const Icon(Icons.person_add),
                label: const Text('Add contact'),
                onPressed: () async {
                  try {
                    await c.addContact(addPeer.text, addKey.text);
                    addPeer.clear();
                    addKey.clear();
                    setSt(() {});
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(const SnackBar(content: Text('Contact added')));
                  } catch (e) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('$e')));
                  }
                },
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                icon: const Icon(Icons.switch_account),
                label: const Text('Switch identity'),
                onPressed: () {
                  Navigator.pop(ctx);
                  c.signOut();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LearnSection extends StatelessWidget {
  const _LearnSection({required this.title, required this.body});
  final String title;
  final String body;
  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ExpansionTile(
        initiallyExpanded: true,
        title: Text(title,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(body,
              style: const TextStyle(fontSize: 13, color: Colors.white70, height: 1.4)),
        ],
      ),
    );
  }
}
