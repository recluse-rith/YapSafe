import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'crypto/ys_crypto.dart';
import 'relay/relay_controller.dart';
import 'ui/branding.dart';
import 'ui/theme.dart';

void main() => runApp(const YapSafeApp());

class YapSafeApp extends StatefulWidget {
  const YapSafeApp({super.key});
  @override
  State<YapSafeApp> createState() => _YapSafeAppState();
}

class _YapSafeAppState extends State<YapSafeApp> {
  final RelayController c = RelayController();
  ThemeMode mode = ThemeMode.dark;
  bool reduceMotion = false;
  bool ready = false;
  String status = 'Initializing YapSafe';

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    final started = DateTime.now();
    setState(() => status = 'Loading local identity');
    await c.init();
    // Explicit profile selection for running independent instances on one PC.
    final profile = Platform.environment['YAPSAFE_PROFILE']?.trim();
    if (profile != null &&
        profile.isNotEmpty &&
        c.storedIdentities.containsKey(profile)) {
      await c.selectIdentity(profile);
    }
    setState(() => status = 'Preparing cryptographic engine');
    await Future<void>.delayed(Duration.zero);
    setState(() => status = 'Initializing secure workspace');
    // brief brand reveal so the splash doesn't flash for a single frame
    final elapsed = DateTime.now().difference(started);
    const minReveal = Duration(milliseconds: 650);
    if (elapsed < minReveal) await Future<void>.delayed(minReveal - elapsed);
    if (mounted) setState(() => ready = true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YapSafe',
      debugShowCheckedModeBanner: false,
      theme: YS.theme(Brightness.light),
      darkTheme: YS.theme(Brightness.dark),
      themeMode: mode,
      home: !ready
          ? _Splash(status: status)
          : AnimatedBuilder(
              animation: c,
              builder: (context, _) {
                if (c.identity == null) {
                  return _IdentityGate(c: c);
                }
                return MainShell(
                  c: c,
                  reduceMotion: reduceMotion,
                  onTheme: (m) => setState(() => mode = m),
                  onReduceMotion: (v) => setState(() => reduceMotion = v),
                  dark: mode == ThemeMode.dark,
                );
              },
            ),
    );
  }
}

// ---------------------------------------------------------------------------
// Splash
// ---------------------------------------------------------------------------
class _Splash extends StatelessWidget {
  const _Splash({required this.status});
  final String status;
  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return Scaffold(
      backgroundColor: yc.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BrandLogo(size: 120),
            const SizedBox(height: 18),
            Text('See the science behind secure communication.',
                style: TextStyle(color: yc.text2, fontSize: 14)),
            const SizedBox(height: 36),
            SizedBox(
              width: 220,
              child: LinearProgressIndicator(
                minHeight: 3,
                backgroundColor: yc.elevated,
                color: yc.primary,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const SizedBox(height: 12),
            Text(status, style: TextStyle(color: yc.text2, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Identity picker / creation
// ---------------------------------------------------------------------------
class _IdentityGate extends StatefulWidget {
  const _IdentityGate({required this.c});
  final RelayController c;
  @override
  State<_IdentityGate> createState() => _IdentityGateState();
}

class _IdentityGateState extends State<_IdentityGate> {
  final idCtrl = TextEditingController(text: 'alice');
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final yc = context.yc;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: BrandLogo(size: 88)),
                  const SizedBox(height: 8),
                  Text('Welcome to YapSafe',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: yc.text)),
                  const SizedBox(height: 4),
                  Text('You are your key. No phone number, no account.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: yc.text2, fontSize: 13)),
                  const SizedBox(height: 24),
                  if (c.storedIdentities.isNotEmpty) ...[
                    Text('Choose an identity',
                        style: TextStyle(color: yc.text2, fontSize: 12)),
                    const SizedBox(height: 8),
                    ...c.storedIdentities.keys.map((id) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            tileColor: yc.elevated,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                            leading: Icon(Icons.key, color: yc.primary),
                            title: Text(id),
                            subtitle: const Text('Ed25519 identity'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => c.selectIdentity(id),
                          ),
                        )),
                    const SizedBox(height: 12),
                    Text('▸ or create a new identity',
                        style: TextStyle(color: yc.text2, fontSize: 12)),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: idCtrl,
                    decoration: const InputDecoration(labelText: 'New user ID'),
                  ),
                  const SizedBox(height: 14),
                  FilledButton.icon(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() => busy = true);
                            try {
                              await c.createIdentity(idCtrl.text);
                            } finally {
                              if (mounted) setState(() => busy = false);
                            }
                          },
                    icon: const Icon(Icons.vpn_key),
                    label: const Text('Generate Ed25519 identity'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Main shell
// ---------------------------------------------------------------------------
class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    required this.c,
    required this.reduceMotion,
    required this.onTheme,
    required this.onReduceMotion,
    required this.dark,
  });
  final RelayController c;
  final bool reduceMotion;
  final ValueChanged<ThemeMode> onTheme;
  final ValueChanged<bool> onReduceMotion;
  final bool dark;
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _section = 0;
  ChatMessage? _selected;
  String? _askedReqId;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_maybeShowRequest);
  }

  @override
  void dispose() {
    c.removeListener(_maybeShowRequest);
    super.dispose();
  }

  void _maybeShowRequest() {
    final req = c.incomingRequest;
    if (req == null || _askedReqId == req.requestId) return;
    _askedReqId = req.requestId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showRequestDialog(req);
    });
  }

  void _showRequestDialog(IncomingRequest req) {
    final yc = context.yc;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Incoming connection request'),
        content: SizedBox(
          width: 380,
          child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${req.from} wants to open a secure session.'),
            const SizedBox(height: 14),
            Row(children: [
              Icon(req.peerVerified ? Icons.verified_user : Icons.warning_amber,
                  size: 16,
                  color: req.peerVerified ? YS.success : YS.warning),
              const SizedBox(width: 6),
              Text(req.peerVerified
                  ? 'Identity verified'
                  : 'Not yet verified — compare the fingerprint'),
            ]),
            const SizedBox(height: 10),
            Text('Fingerprint', style: TextStyle(fontSize: 12, color: yc.text2)),
            SelectableText(req.fingerprint,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 15)),
            const SizedBox(height: 10),
            Text('Signature: ${req.signatureValid ? "valid" : "INVALID"}',
                style: TextStyle(
                    color: req.signatureValid ? yc.text2 : YS.error,
                    fontSize: 12)),
            const SizedBox(height: 8),
            Text(
                'Accepting proves you trust this identity. The session still needs a '
                'cryptographic handshake before messaging is enabled.',
                style: TextStyle(fontSize: 12, color: yc.text2)),
          ],
        ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () {
                c.rejectRequest();
                Navigator.pop(ctx);
              },
              child: const Text('Reject')),
          FilledButton(
              onPressed: () {
                c.acceptRequest();
                Navigator.pop(ctx);
                setState(() => _section = 1); // open Connection Explorer
              },
              child: const Text('Accept connection')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return Scaffold(
      body: LayoutBuilder(builder: (context, box) {
        final compact = box.maxWidth < 1100;
        return Row(
          children: [
            _Sidebar(
              c: c,
              section: _section,
              compact: compact,
              onSelect: (i) => setState(() => _section = i),
            ),
            VerticalDivider(width: 1, color: yc.border),
            Expanded(child: _body()),
          ],
        );
      }),
    );
  }

  Widget _body() {
    switch (_section) {
      case 1:
        return ExplorerView(c: c, reduceMotion: widget.reduceMotion);
      case 2:
        return InspectorView(c: c, initial: _selected);
      case 3:
        return LabView(c: c);
      case 4:
        return ObservatoryView(c: c);
      case 5:
        return SettingsView(
          c: c,
          dark: widget.dark,
          onTheme: widget.onTheme,
          reduceMotion: widget.reduceMotion,
          onReduceMotion: widget.onReduceMotion,
        );
      default:
        return ChatView(
          c: c,
          reduceMotion: widget.reduceMotion,
          onInspect: (m) => setState(() {
            _selected = m;
            _section = 2;
          }),
          onExplorer: () => setState(() => _section = 1),
        );
    }
  }
}

// ---------------------------------------------------------------------------
// Sidebar
// ---------------------------------------------------------------------------
class _Sidebar extends StatelessWidget {
  const _Sidebar(
      {required this.c,
      required this.section,
      required this.onSelect,
      this.compact = false});
  final RelayController c;
  final int section;
  final ValueChanged<int> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    const items = [
      (Icons.chat_bubble_outline, Icons.chat_bubble, 'Secure Chat'),
      (Icons.account_tree_outlined, Icons.account_tree, 'Connection Explorer'),
      (Icons.manage_search, Icons.manage_search, 'Message Inspector'),
      (Icons.science_outlined, Icons.science, 'Security Lab'),
      (Icons.radar_outlined, Icons.radar, 'Network Observatory'),
      (Icons.settings_outlined, Icons.settings, 'Settings'),
    ];
    return Container(
      width: compact ? 76 : 250,
      color: yc.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(compact ? 0 : 16, 18, compact ? 0 : 16, 10),
            child: compact
                ? const Center(child: BrandMark(size: 30))
                : Row(children: [
                    const BrandMark(size: 30),
                    const SizedBox(width: 10),
                    Text('YapSafe',
                        style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: yc.text)),
                  ]),
          ),
          Divider(color: yc.border),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 8, vertical: 8),
              children: [
                for (var i = 0; i < items.length; i++)
                  compact
                      ? Tooltip(
                          message: items[i].$3,
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Material(
                              color: section == i
                                  ? yc.primary.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(10),
                                onTap: () => onSelect(i),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  child: Icon(
                                      section == i ? items[i].$2 : items[i].$1,
                                      size: 20,
                                      color: section == i ? yc.primary : yc.text2),
                                ),
                              ),
                            ),
                          ),
                        )
                      : _NavItem(
                          icon: section == i ? items[i].$2 : items[i].$1,
                          label: items[i].$3,
                          selected: section == i,
                          onTap: () => onSelect(i),
                        ),
              ],
            ),
          ),
          Divider(color: yc.border),
          if (compact)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(children: [
                Icon(c.secure ? Icons.lock : Icons.lock_open,
                    size: 15, color: c.secure ? YS.success : YS.warning),
                const SizedBox(height: 6),
                Icon(c.connected ? Icons.cloud_done : Icons.cloud_off,
                    size: 15, color: c.connected ? YS.success : yc.text2),
              ]),
            )
          else
            _SidebarStatus(c: c),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(
      {required this.icon,
      required this.label,
      required this.selected,
      required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return Material(
      color: selected ? yc.primary.withValues(alpha: 0.12) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(children: [
            Icon(icon,
                size: 18, color: selected ? yc.primary : yc.text2),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  style: TextStyle(
                      fontSize: 13,
                      color: selected ? yc.primary : yc.text2,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w400)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _SidebarStatus extends StatelessWidget {
  const _SidebarStatus({required this.c});
  final RelayController c;
  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    Widget line(IconData i, String t, Color col) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Icon(i, size: 14, color: col),
            const SizedBox(width: 8),
            Expanded(
                child: Text(t,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: yc.text2))),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(Icons.person_outline, c.myId.isEmpty ? 'no identity' : c.myId,
              yc.crypt),
          line(
              c.connected ? Icons.cloud_done : Icons.cloud_off,
              c.connected ? 'relay connected' : 'relay offline',
              c.connected ? YS.success : yc.text2),
          if (c.peerId.isNotEmpty)
            line(Icons.people_outline, 'peer: ${c.peerId}', yc.network),
          line(
              c.secure ? Icons.lock : Icons.lock_open,
              c.secure ? 'secure session' : 'not secure',
              c.secure ? YS.success : YS.warning),
        ],
      ),
    );
  }
}

// Reusable bits
Widget _panel(BuildContext context,
    {required Widget child, EdgeInsets? padding}) {
  final yc = context.yc;
  return Container(
    decoration: BoxDecoration(
      color: yc.surface,
      border: Border.all(color: yc.border),
      borderRadius: BorderRadius.circular(14),
    ),
    padding: padding ?? const EdgeInsets.all(16),
    child: child,
  );
}

Widget _mono(String s, {double size = 12, Color? color}) => SelectableText(s,
    style: TextStyle(
        fontFamily: 'monospace', fontSize: size, color: color));

/// Long cryptographic values must never overflow: they scroll inside their box.
Widget _monoScroll(String s, {double size = 11, Color? color}) =>
    SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _mono(s, size: size, color: color),
    );

Widget _tag(String label, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: color)),
    );

// ---------------------------------------------------------------------------
// Secure Chat
// ---------------------------------------------------------------------------
/// Pre-chat transcript of the real, per-session public credentials exchanged
/// during connection setup. Secrets are masked as ***** and never shown.
class _TranscriptPanel extends StatelessWidget {
  const _TranscriptPanel({required this.c});
  final RelayController c;

  static const _types = {
    'RELAY_LOGGED_IN',
    'PEER_KEY_FETCHED',
    'PEER_IDENTITY_VERIFIED',
    'CONNECTION_REQUEST_SENT',
    'CONNECTION_REQUEST_RECEIVED',
    'CONNECTION_APPROVED',
    'EPHEMERAL_KEY_GENERATED',
    'HANDSHAKE_SENT',
    'HANDSHAKE_RECEIVED',
    'SIGNATURE_VERIFIED',
    'SHARED_SECRET_COMPUTED',
    'SESSION_KEYS_DERIVED',
    'SESSION_ESTABLISHED',
  };

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final hasChat = c.messages
        .any((m) => m.kind == MsgKind.mine || m.kind == MsgKind.theirs);
    if (c.events.isEmpty || (c.secure && hasChat)) {
      return const SizedBox.shrink();
    }
    final evs = c.events.where((e) => _types.contains(e.type)).toList();
    if (evs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      child: Container(
        height: 178,
        decoration: BoxDecoration(
          color: yc.elevated,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: yc.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(children: [
                Icon(Icons.key, size: 14, color: yc.crypt),
                const SizedBox(width: 8),
                Text('Connection transcript · public data',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: yc.text)),
                const Spacer(),
                _tag('unique to this session', yc.crypt),
              ]),
            ),
            Divider(color: yc.border, height: 1),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                children: [
                  for (final e in evs) _entry(yc, e),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _entry(YColor yc, CryptoEvent e) {
    final label = e.type.replaceAll('_', ' ');
    final rows = <Widget>[];
    for (final kv in e.data.entries) {
      rows.add(Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 92,
              child: Text(kv.key,
                  style: TextStyle(fontSize: 10, color: yc.text2))),
          Expanded(child: _monoScroll('${kv.value}', size: 10, color: yc.text)),
        ]),
      ));
    }
    if (e.type == 'SHARED_SECRET_COMPUTED') {
      rows.add(_masked(yc, 'shared secret', '*****  (never transmitted)'));
    }
    if (e.type == 'SESSION_KEYS_DERIVED') {
      rows.add(_masked(yc, 'key A→B', '*****'));
      rows.add(_masked(yc, 'key B→A', '*****'));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.chevron_right, size: 12, color: yc.crypt),
          const SizedBox(width: 2),
          Flexible(
            child: Text(label,
                style: TextStyle(
                    fontSize: 10,
                    letterSpacing: 0.5,
                    color: yc.crypt,
                    fontWeight: FontWeight.w600)),
          ),
        ]),
        ...rows,
      ]),
    );
  }

  Widget _masked(YColor yc, String k, String v) => Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(children: [
          SizedBox(
              width: 92,
              child: Text(k, style: TextStyle(fontSize: 10, color: yc.text2))),
          Text(v, style: TextStyle(fontSize: 10, color: YS.warning)),
        ]),
      );
}

class ChatView extends StatefulWidget {
  const ChatView({
    super.key,
    required this.c,
    required this.reduceMotion,
    required this.onInspect,
    required this.onExplorer,
  });
  final RelayController c;
  final bool reduceMotion;
  final ValueChanged<ChatMessage> onInspect;
  final VoidCallback onExplorer;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final serverCtrl = TextEditingController();
  final peerCtrl = TextEditingController();
  final inputCtrl = TextEditingController();
  final scroll = ScrollController();
  bool showRight = true;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    serverCtrl.text = c.serverAddr;
    peerCtrl.text = c.suggestedPeer;
    c.addListener(_scrollDown);
  }

  @override
  void dispose() {
    c.removeListener(_scrollDown);
    serverCtrl.dispose();
    peerCtrl.dispose();
    inputCtrl.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _scrollDown() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (scroll.hasClients) {
        scroll.animateTo(scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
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

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final showContactsPanel = w >= 900;
      final showRightPanel = w >= 1200 && showRight;
      return Row(
        children: [
          if (showContactsPanel) ...[
            SizedBox(
                width: w >= 1500 ? 300 : 250,
                child: _contactsPanel(context, yc)),
            VerticalDivider(width: 1, color: yc.border),
          ],
          Expanded(
            child: _conversation(
              context,
              yc,
              onContacts: showContactsPanel
                  ? null
                  : () => _sheet(
                      context, 'Contacts', _contactsPanel(context, yc)),
              onSession: showRightPanel
                  ? null
                  : () =>
                      _sheet(context, 'Session', _sessionPanel(context, yc)),
            ),
          ),
          if (showRightPanel) ...[
            VerticalDivider(width: 1, color: yc.border),
            SizedBox(width: 300, child: _sessionPanel(context, yc)),
          ],
        ],
      );
    });
  }

  void _sheet(BuildContext context, String title, Widget child) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.7,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(title,
                      style: const TextStyle(fontWeight: FontWeight.bold))),
            ),
            const SizedBox(height: 8),
            Expanded(child: child),
          ]),
        ),
      ),
    );
  }

  Widget _contactsPanel(BuildContext context, YColor yc) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.myId,
                style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: yc.text)),
            const SizedBox(height: 2),
            _mono(c.identity!.fingerprint, size: 10, color: yc.text2),
          ]),
        ),
        Divider(color: yc.border),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text('TRUSTED CONTACTS',
                  style: TextStyle(fontSize: 10, color: yc.text2, letterSpacing: 1)),
              const SizedBox(height: 8),
              if (c.contacts.isEmpty)
                Text('Add a contact in Settings.',
                    style: TextStyle(fontSize: 12, color: yc.text2)),
              ...c.contacts.entries.map((e) {
                final verified = c.verifiedPeers.contains(e.key);
                final isPeer = c.peerId == e.key;
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 6),
                  selected: isPeer,
                  selectedTileColor: yc.primary.withValues(alpha: 0.08),
                  leading: Icon(
                      verified ? Icons.verified_user : Icons.person_outline,
                      size: 18,
                      color: verified ? YS.success : yc.text2),
                  title: Text(e.key, style: TextStyle(color: yc.text, fontSize: 13)),
                  subtitle: _mono(fingerprintOf(e.value).split(' ').first,
                      size: 9, color: yc.text2),
                  trailing: c.peerOnline && c.peerId == e.key
                      ? const Icon(Icons.circle, size: 8, color: YS.success)
                      : null,
                  onTap: () => setState(() => peerCtrl.text = e.key),
                );
              }),
            ],
          ),
        ),
        Divider(color: yc.border),
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: peerCtrl,
            enabled: !c.connected,
            decoration: InputDecoration(
                labelText: 'Peer ID',
                helperText: c.connected ? 'connected to ${c.peerId}' : null),
          ),
        ),
      ],
    );
  }

  Widget _conversation(BuildContext context, YColor yc,
      {VoidCallback? onContacts, VoidCallback? onSession}) {
    return Column(
      children: [
        _chatHeader(context, yc, onContacts: onContacts, onSession: onSession),
        Divider(color: yc.border),
        if (c.attackMode.isNotEmpty)
          _banner(context, YS.error, 'Relay ATTACK MODE: ${c.attackMode}',
              sub: 'Messages are corrupted/replayed. Turn off in the Security Lab.',
              action: TextButton(
                  onPressed: () => c.setAttack(''),
                  child: const Text('Turn off'))),
        if (c.needsVerification)
          _banner(context, YS.warning, 'Verify ${c.peerId} before chatting',
              sub: 'Fingerprint: ${c.peerFingerprint ?? ""}',
              action: FilledButton(
                  onPressed: c.verifyPeer,
                  child: const Text('I verified — trust key'))),
        if (c.awaitingApproval)
          _banner(context, YS.warning,
              'Waiting for ${c.peerId} to approve the connection…'),
        if (c.approved && !c.secure)
          _banner(context, YS.success,
              'Approved — establishing secure session…'),
        _TranscriptPanel(c: c),
        Expanded(
          child: c.messages.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                      c.secure
                          ? 'Secure session active — type below.'
                          : 'Follow these steps:\n\n'
                              '1. Set the Peer ID and tap Connect.\n'
                              '2. Compare the fingerprint and tap "I verified".\n'
                              '3. Approve the incoming connection request.\n'
                              '4. Chat once the session is secure.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: yc.text2, height: 1.5),
                    ),
                  ),
                )
              : ListView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.all(16),
                  itemCount: c.messages.length,
                  itemBuilder: (context, i) => _bubble(c.messages[i], yc),
                ),
        ),
        if (c.secure) _composer(yc),
      ],
    );
  }

  Widget _chatHeader(BuildContext context, YColor yc,
      {VoidCallback? onContacts, VoidCallback? onSession}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: yc.elevated,
                child: Text(
                    c.peerId.isEmpty ? '?' : c.peerId[0].toUpperCase(),
                    style: TextStyle(
                        color: yc.primary, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          c.peerId.isEmpty
                              ? 'No peer selected'
                              : c.peerId,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: yc.text)),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _statusDot(c.secure, yc),
                          Text(
                              c.secure
                                  ? 'Secure · AES-256-GCM'
                                  : (c.connected
                                      ? 'Connected · no session'
                                      : 'Offline'),
                              style: TextStyle(
                                  fontSize: 11, color: yc.text2)),
                        ],
                      ),
                    ]),
              ),
              if (onContacts != null)
                IconButton(
                    tooltip: 'Contacts',
                    onPressed: onContacts,
                    icon: Icon(Icons.people_outline,
                        size: 18, color: yc.text2)),
              if (onSession != null)
                IconButton(
                    tooltip: 'Session details',
                    onPressed: onSession,
                    icon: Icon(Icons.view_sidebar_outlined,
                        size: 18, color: yc.text2))
              else
                IconButton(
                    tooltip: 'Toggle session panel',
                    onPressed: () => setState(() => showRight = !showRight),
                    icon: Icon(
                        showRight
                            ? Icons.view_sidebar
                            : Icons.view_sidebar_outlined,
                        size: 18,
                        color: yc.text2)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: serverCtrl,
                  enabled: !c.connected,
                  decoration: const InputDecoration(
                      labelText: 'Relay host:port', isDense: true),
                ),
              ),
              const SizedBox(width: 8),
              if (c.connected)
                OutlinedButton.icon(
                    onPressed: c.disconnect,
                    icon: const Icon(Icons.link_off, size: 16),
                    label: const Text('Disconnect'))
              else
                FilledButton.icon(
                    onPressed: _connect,
                    icon: const Icon(Icons.link, size: 16),
                    label: const Text('Connect')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusDot(bool ok, YColor yc) => Icon(Icons.circle,
      size: 8, color: ok ? YS.success : yc.text2);

  Widget _banner(BuildContext context, Color color, String title,
      {String? sub, Widget? action}) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(children: [
        Icon(Icons.info_outline, size: 16, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
            if (sub != null)
              Text(sub, style: TextStyle(color: color.withValues(alpha: 0.8), fontSize: 11)),
          ]),
        ),
        if (action != null) action,
      ]),
    );
  }

  Widget _composer(YColor yc) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: inputCtrl,
            onSubmitted: (_) => _send(),
            decoration: const InputDecoration(hintText: 'Type an encrypted message…'),
          ),
        ),
        const SizedBox(width: 10),
        IconButton.filled(onPressed: _send, icon: const Icon(Icons.send, size: 18)),
      ]),
    );
  }

  void _send() {
    c.sendText(inputCtrl.text);
    inputCtrl.clear();
  }

  Widget _bubble(ChatMessage m, YColor yc) {
    if (m.kind == MsgKind.system) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Text(m.text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: yc.text2)),
      ));
    }
    if (m.kind == MsgKind.error) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
            color: YS.error.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: YS.error.withValues(alpha: 0.4))),
        child: Row(children: [
          const Icon(Icons.gpp_bad, size: 16, color: YS.error),
          const SizedBox(width: 8),
          Expanded(
              child: Text(m.text,
                  style: const TextStyle(color: YS.error, fontSize: 12))),
        ]),
      );
    }
    final mine = m.kind == MsgKind.mine;
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 460),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? yc.primary.withValues(alpha: 0.16) : yc.elevated,
        border: Border.all(
            color: mine ? yc.primary.withValues(alpha: 0.35) : yc.border),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(m.text, style: TextStyle(color: yc.text, fontSize: 14)),
        if (m.inspector != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.shield_outlined, size: 11, color: yc.text2),
              const SizedBox(width: 4),
              Text('seq ${m.inspector!.seq} · tap to inspect',
                  style: TextStyle(fontSize: 10, color: yc.text2)),
            ]),
          ),
      ]),
    );
    final t =
        '${m.time.hour.toString().padLeft(2, '0')}:${m.time.minute.toString().padLeft(2, '0')}';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: m.inspector == null
            ? null
            : () {
                widget.onInspect(m);
              },
        child: Column(
          crossAxisAlignment:
              mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            bubble,
            Padding(
              padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
              child: Text(t, style: TextStyle(fontSize: 9, color: yc.text2)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sessionPanel(BuildContext context, YColor yc) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(children: [
          Icon(Icons.shield_outlined, size: 16, color: yc.primary),
          const SizedBox(width: 8),
          Text('Session', style: TextStyle(fontWeight: FontWeight.bold, color: yc.text)),
        ]),
        const SizedBox(height: 12),
        _kv('Status', c.secure ? 'secure' : (c.connected ? 'no session' : 'offline'), yc),
        _kv('Peer verified', c.peerVerified ? 'yes' : 'no', yc),
        _kv('Approved', c.approved ? 'yes' : 'no', yc),
        _kv('Key exchange', 'X25519', yc),
        _kv('KDF', 'HKDF-SHA256', yc),
        _kv('Encryption', 'AES-256-GCM', yc),
        _kv('Session age',
            c.sessionStartedAt == null
                ? '—'
                : '${DateTime.now().difference(c.sessionStartedAt!).inSeconds}s',
            yc),
        const Divider(height: 24),
        _kv('Encrypted', '${c.messagesEncrypted}', yc),
        _kv('Decrypted', '${c.messagesDecrypted}', yc),
        _kv('Replays rejected', '${c.replayRejected}', yc),
        _kv('Auth failures', '${c.authFailures}', yc),
        if (c.handshakeVerifiedFingerprint != null) ...[
          const Divider(height: 24),
          Text('Verified fingerprint',
              style: TextStyle(fontSize: 11, color: yc.text2)),
          const SizedBox(height: 4),
          _mono(c.handshakeVerifiedFingerprint!, size: 11),
        ],
        const SizedBox(height: 16),
        OutlinedButton.icon(
            onPressed: widget.onExplorer,
            icon: const Icon(Icons.account_tree, size: 16),
            label: const Text('Connection Explorer')),
        const SizedBox(height: 6),
        OutlinedButton.icon(
            onPressed: c.destroyKeys,
            icon: const Icon(Icons.lock_open, size: 16),
            label: const Text('Destroy keys')),
      ],
    );
  }

  Widget _kv(String k, String v, YColor yc) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontSize: 12, color: yc.text2)),
          Flexible(
              child: Text(v,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 12,
                      color: yc.text,
                      fontFamily: 'monospace'))),
        ]),
      );
}

// ---------------------------------------------------------------------------
// Connection Explorer
// ---------------------------------------------------------------------------
class _Stage {
  final String key;
  final String label;
  final List<String> types;
  final String explain;
  final String algorithm;
  final bool transmitted; // sends data over the network
  _Stage(this.key, this.label, this.types, this.explain, this.algorithm,
      {this.transmitted = false});
}

final List<_Stage> _stages = [
  _Stage('id', 'Ed25519 identity loaded', ['IDENTITY_LOADED'],
      'Your long-term Ed25519 key pair exists. The private seed stays on the device.',
      'Ed25519'),
  _Stage('net', 'Network connection to relay', ['RELAY_CONNECTED'],
      'A TCP connection is opened to the untrusted relay.', 'TCP'),
  _Stage('login', 'Registered with the relay', ['RELAY_LOGGED_IN'],
      'You sign the relay challenge to prove key ownership and register your name.',
      'Ed25519',
      transmitted: true),
  _Stage('req', 'Connection request', ['CONNECTION_REQUEST_SENT', 'CONNECTION_REQUEST_RECEIVED'],
      'The initiator asks for a session; the request is signed and bound to a request id.',
      'Ed25519',
      transmitted: true),
  _Stage('verify', 'Identity verified', ['PEER_IDENTITY_VERIFIED', 'PEER_KEY_FETCHED'],
      'The peer key is pinned to a fingerprint you confirmed out of band.',
      'SHA-256'),
  _Stage('approve', 'Recipient approved', ['CONNECTION_APPROVED'],
      'The recipient explicitly accepts; the approval is signed and bound to the request.',
      'Ed25519',
      transmitted: true),
  _Stage('eph', 'Ephemeral X25519 keys generated', ['EPHEMERAL_KEY_GENERATED'],
      'Each side creates a fresh X25519 key pair for forward secrecy.', 'X25519'),
  _Stage('hs', 'Handshake signed & sent', ['HANDSHAKE_SIGNED', 'HANDSHAKE_SENT', 'HANDSHAKE_RECEIVED'],
      'The ephemeral public key is signed with the identity key and transmitted.',
      'Ed25519',
      transmitted: true),
  _Stage('sig', 'Peer signature verified', ['SIGNATURE_VERIFIED'],
      'The signature is checked against the trusted peer key, defeating MITM.',
      'Ed25519'),
  _Stage('shared', 'Shared secret computed', ['SHARED_SECRET_COMPUTED'],
      'X25519 derives the same secret on both sides; it is never transmitted.',
      'X25519'),
  _Stage('kdf', 'Session keys derived', ['SESSION_KEYS_DERIVED'],
      'HKDF-SHA256 derives separate A→B and B→A AES-256-GCM keys.', 'HKDF-SHA256'),
  _Stage('confirm', 'Key confirmation', ['KEY_CONFIRMATION_SENT', 'KEY_CONFIRMATION_VERIFIED'],
      'An encrypted empty message proves the peer holds the new keys.', 'AES-256-GCM',
      transmitted: true),
  _Stage('est', 'Secure session established', ['SESSION_ESTABLISHED'],
      'Keys are confirmed; encrypted messaging is now enabled.', '—'),
];

class ExplorerView extends StatefulWidget {
  const ExplorerView({super.key, required this.c, required this.reduceMotion});
  final RelayController c;
  final bool reduceMotion;
  @override
  State<ExplorerView> createState() => _ExplorerViewState();
}

class _ExplorerViewState extends State<ExplorerView> {
  int _cursor = -1;
  bool _live = true;
  bool _playing = false;
  double _speed = 1.0;
  Timer? _timer;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _cursor = _completedCount() - 1;
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _timer?.cancel();
    super.dispose();
  }

  CryptoEvent? _eventFor(_Stage s) {
    for (final type in s.types) {
      final matches = c.events.where((e) => e.type == type);
      if (matches.isNotEmpty) return matches.last;
    }
    return null;
  }

  int _completedCount() {
    var n = 0;
    for (final s in _stages) {
      if (_eventFor(s) != null) n++;
    }
    return n;
  }

  void _onChange() {
    if (_live) {
      final done = _completedCount() - 1;
      if (done != _cursor) setState(() => _cursor = done);
    }
  }

  void _play() {
    _timer?.cancel();
    setState(() {
      _live = false;
      _playing = true;
      if (_cursor >= _completedCount() - 1) _cursor = -1;
    });
    _tick();
  }

  void _tick() {
    _timer = Timer(Duration(milliseconds: (900 / _speed).round()), () {
      if (!mounted) return;
      final max = _completedCount() - 1;
      if (_cursor >= max) {
        setState(() => _playing = false);
        return;
      }
      setState(() => _cursor++);
      _tick();
    });
  }

  void _pause() {
    _timer?.cancel();
    setState(() => _playing = false);
  }

  void _prev() => setState(() {
        _live = false;
        _pause();
        if (_cursor > -1) _cursor--;
      });

  void _next() => setState(() {
        _live = false;
        _pause();
        if (_cursor < _completedCount() - 1) _cursor++;
      });

  void _restart() => setState(() {
        _live = false;
        _pause();
        _cursor = -1;
      });

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final sel = (_cursor >= 0 && _cursor < _stages.length) ? _stages[_cursor] : null;
    final selEvent = sel == null ? null : _eventFor(sel);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final wide = w >= 1100;
      return Column(
        children: [
          _header(yc),
          Divider(color: yc.border),
          Expanded(
            child: wide
                ? Row(
                    children: [
                      SizedBox(width: 250, child: _stageList(yc)),
                      VerticalDivider(width: 1, color: yc.border),
                      Expanded(child: _visualization(yc, sel)),
                      VerticalDivider(width: 1, color: yc.border),
                      SizedBox(width: 320, child: _details(yc, sel, selEvent)),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            SizedBox(width: w >= 820 ? 220 : 150, child: _stageList(yc)),
                            VerticalDivider(width: 1, color: yc.border),
                            Expanded(child: _visualization(yc, sel)),
                          ],
                        ),
                      ),
                      Divider(color: yc.border),
                      SizedBox(
                          height: 190, child: _details(yc, sel, selEvent)),
                    ],
                  ),
          ),
          Divider(color: yc.border),
          _controls(yc),
        ],
      );
    });
  }

  Widget _header(YColor yc) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
        child: Row(children: [
          Icon(Icons.account_tree, size: 18, color: yc.primary),
          const SizedBox(width: 10),
          Text('Connection Explorer',
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold, color: yc.text)),
          const SizedBox(width: 12),
          _tag(_live ? 'LIVE' : 'PLAYBACK', _live ? YS.success : YS.warning),
          const Spacer(),
          Text('${_completedCount()}/${_stages.length} stages',
              style: TextStyle(fontSize: 12, color: yc.text2)),
        ]),
      );

  Widget _stageList(YColor yc) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      itemCount: _stages.length,
      itemBuilder: (_, i) {
        final s = _stages[i];
        final completed = _eventFor(s) != null;
        final failed = c.events.any((e) =>
            e.ok == false && s.types.contains(e.type));
        final current = i == _cursor;
        final color = failed
            ? YS.error
            : completed
                ? YS.success
                : (current ? yc.primary : yc.text2);
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() {
            _live = false;
            _cursor = i;
          }),
          child: Container(
            margin: const EdgeInsets.only(bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: current ? yc.primary.withValues(alpha: 0.10) : null,
              borderRadius: BorderRadius.circular(8),
              border: current
                  ? Border.all(color: yc.primary.withValues(alpha: 0.4))
                  : null,
            ),
            child: Row(children: [
              Icon(
                  failed
                      ? Icons.cancel
                      : completed
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                  size: 15,
                  color: color),
              const SizedBox(width: 8),
              Expanded(
                  child: Text(s.label,
                      style: TextStyle(fontSize: 12, color: color))),
            ]),
          ),
        );
      },
    );
  }

  Widget _visualization(YColor yc, _Stage? sel) {
    final direction = sel == null
        ? 0
        : sel.transmitted
            ? 1
            : 0;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth;
      final h = box.maxHeight;
      return Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: SizedBox(
                width: w * 0.82,
                height: h * 0.7,
                child: CustomPaint(
                    painter: _LinkPainter(yc, direction)),
              ),
            ),
          ),
          Align(
            alignment: Alignment(0, -0.55),
            child: _node(yc, 'Alice', Icons.person, yc.crypt,
                sel == null ? 'idle' : (sel.transmitted ? 'sending' : 'computing')),
          ),
          Align(
            alignment: const Alignment(0, 0),
            child: _node(yc, 'Relay (untrusted)', Icons.dns, yc.network,
                sel?.transmitted == true ? 'routing' : 'idle'),
          ),
          Align(
            alignment: const Alignment(0, 0.55),
            child: _node(yc, 'Bob', Icons.person, yc.crypt,
                sel == null ? 'idle' : (sel.transmitted ? 'receiving' : 'computing')),
          ),
          if (sel != null)
            Align(
              alignment: const Alignment(0, -0.9),
              child: _tag(
                  sel.transmitted ? 'network message' : 'local operation only',
                  sel.transmitted ? yc.network : yc.primary),
            ),
        ],
      );
    });
  }

  Widget _node(YColor yc, String name, IconData icon, Color color, String state) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: yc.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.5)),
        boxShadow: [
          BoxShadow(color: color.withValues(alpha: 0.10), blurRadius: 18)
        ],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 6),
        Text(name,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: yc.text)),
        Text(state, style: TextStyle(fontSize: 10, color: yc.text2)),
      ]),
    );
  }

  Widget _details(YColor yc, _Stage? sel, CryptoEvent? e) {
    if (sel == null) {
      return Center(
          child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text('Select a stage to see what happens and why.',
            textAlign: TextAlign.center,
            style: TextStyle(color: yc.text2, fontSize: 12)),
      ));
    }
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(sel.label,
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.bold, color: yc.text)),
        const SizedBox(height: 8),
        _tag(sel.algorithm, yc.crypt),
        const SizedBox(height: 12),
        Text(sel.explain,
            style: TextStyle(fontSize: 13, color: yc.text2, height: 1.45)),
        const SizedBox(height: 12),
        _kvRow('Transmitted?', sel.transmitted ? 'yes (public metadata)' : 'no (local only)', yc),
        _kvRow('Confirms success', e?.ok == true ? 'verified event' : (e == null ? 'pending' : 'failed'), yc),
        if (e != null) ...[
          const Divider(height: 24),
          Text('Actual event', style: TextStyle(fontSize: 11, color: yc.text2)),
          const SizedBox(height: 4),
          Text(e.summary, style: TextStyle(fontSize: 12, color: yc.text)),
          const SizedBox(height: 8),
          ...e.data.entries.map((kv) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: _mono('${kv.key}: ${kv.value}', size: 10, color: yc.text2),
              )),
        ],
        const SizedBox(height: 12),
        Text(
            'Private keys, the shared secret and session keys are never shown — only their existence and purpose.',
            style: TextStyle(fontSize: 11, color: yc.text2, height: 1.4)),
      ],
    );
  }

  Widget _kvRow(String k, String v, YColor yc) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontSize: 11, color: yc.text2)),
          Flexible(
              child: Text(v,
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 11, color: yc.text))),
        ]),
      );

  Widget _controls(YColor yc) {
    final max = _completedCount() - 1;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
        IconButton(
            tooltip: 'Live',
            onPressed: () => setState(() {
                  _live = true;
                  _pause();
                  _cursor = max;
                }),
            icon: Icon(Icons.sensors, color: _live ? YS.success : yc.text2)),
        IconButton(
            tooltip: 'Restart',
            onPressed: _restart,
            icon: Icon(Icons.replay, color: yc.text2)),
        IconButton(
            tooltip: 'Previous',
            onPressed: _prev,
            icon: Icon(Icons.skip_previous, color: yc.text2)),
        IconButton(
            tooltip: _playing ? 'Pause' : 'Play',
            onPressed: _playing ? _pause : _play,
            icon: Icon(_playing ? Icons.pause : Icons.play_arrow,
                color: yc.primary)),
        IconButton(
            tooltip: 'Next',
            onPressed: _next,
            icon: Icon(Icons.skip_next, color: yc.text2)),
        const SizedBox(width: 8),
        Text('Speed', style: TextStyle(fontSize: 11, color: yc.text2)),
        const SizedBox(width: 6),
        DropdownButton<double>(
          value: _speed,
          underline: const SizedBox.shrink(),
          items: const [
            DropdownMenuItem(value: 0.5, child: Text('0.5×')),
            DropdownMenuItem(value: 1.0, child: Text('1×')),
            DropdownMenuItem(value: 2.0, child: Text('2×')),
          ],
          onChanged: (v) => setState(() => _speed = v ?? 1.0),
        ),
        const SizedBox(width: 20),
        Text('stage ${_cursor + 1} / ${_stages.length}',
            style: TextStyle(fontSize: 11, color: yc.text2)),
        ]),
      ),
    );
  }
}

class _LinkPainter extends CustomPainter {
  _LinkPainter(this.yc, this.direction);
  final YColor yc;
  final int direction;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = yc.border
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    final cx = size.width / 2;
    canvas.drawLine(Offset(cx, size.height * 0.18),
        Offset(cx, size.height * 0.82), p);
    final dot = Paint()..color = yc.primary;
    if (direction == 1) {
      canvas.drawCircle(
          Offset(cx, size.height * 0.5), 5, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _LinkPainter old) =>
      old.direction != direction || old.yc != yc;
}

// ---------------------------------------------------------------------------
// Message Inspector
// ---------------------------------------------------------------------------
class InspectorView extends StatefulWidget {
  const InspectorView({super.key, required this.c, this.initial});
  final RelayController c;
  final ChatMessage? initial;
  @override
  State<InspectorView> createState() => _InspectorViewState();
}

class _InspectorViewState extends State<InspectorView> {
  ChatMessage? _sel;
  bool _hex = false;
  int _perspective = 0;

  @override
  void initState() {
    super.initState();
    _sel = widget.initial;
  }

  RelayController get c => widget.c;

  String _bytes(List<int> b) => _hex ? hex(b) : base64.encode(b);

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final inspected = c.messages.where((m) => m.inspector != null).toList();
    return LayoutBuilder(builder: (context, box) {
      final narrow = box.maxWidth < 900;
      if (narrow) {
        _sel ??= inspected.isEmpty ? null : inspected.last;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
              child: Row(children: [
                Icon(Icons.manage_search, size: 18, color: yc.primary),
                const SizedBox(width: 8),
                Text('Message Inspector',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: yc.text)),
                const Spacer(),
                DropdownButton<int>(
                  value: _sel == null ? null : inspected.indexOf(_sel!),
                  hint: const Text('select'),
                  underline: const SizedBox.shrink(),
                  items: [
                    for (var i = 0; i < inspected.length; i++)
                      DropdownMenuItem(
                          value: i,
                          child: Text(
                              'seq ${inspected[i].inspector!.seq} · ${inspected[i].text}',
                              overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (i) => setState(
                      () => _sel = i == null ? null : inspected[i]),
                ),
              ]),
            ),
            Divider(color: yc.border),
            Expanded(child: _sel == null ? _empty(yc) : _detail(yc, _sel!)),
          ],
        );
      }
      return Row(
        children: [
          SizedBox(width: 260, child: _list(yc, inspected)),
          VerticalDivider(width: 1, color: yc.border),
          Expanded(child: _sel == null ? _empty(yc) : _detail(yc, _sel!)),
        ],
      );
    });
  }

  Widget _list(YColor yc, List<ChatMessage> msgs) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Row(children: [
          Icon(Icons.manage_search, size: 18, color: yc.primary),
          const SizedBox(width: 8),
          Flexible(
            child: Text('Message Inspector',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.bold, color: yc.text)),
          ),
        ]),
      ),
      Divider(color: yc.border),
      Expanded(
        child: msgs.isEmpty
            ? Center(
                child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text('Send or receive a message, then select it here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: yc.text2, fontSize: 12)),
              ))
            : ListView.builder(
                padding: const EdgeInsets.all(8),
                itemCount: msgs.length,
                itemBuilder: (_, i) {
                  final m = msgs.reversed.elementAt(i);
                  final active = identical(m, _sel);
                  return ListTile(
                    dense: true,
                    selected: active,
                    selectedTileColor: yc.primary.withValues(alpha: 0.08),
                    leading: Icon(
                        m.kind == MsgKind.mine ? Icons.lock : Icons.lock_open,
                        size: 16,
                        color: yc.primary),
                    title: Text(m.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: yc.text)),
                    subtitle: Text('seq ${m.inspector!.seq}',
                        style: TextStyle(fontSize: 10, color: yc.text2)),
                    onTap: () => setState(() => _sel = m),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _empty(YColor yc) => Center(
        child: Text('Select a message to inspect its encryption.',
            style: TextStyle(color: yc.text2)),
      );

  Widget _detail(YColor yc, ChatMessage m) {
    final ins = m.inspector!;
    final ctBytes = unb64(ins.ciphertextB64);
    final cipherOnly = ctBytes.length > 16
        ? ctBytes.sublist(0, ctBytes.length - 16)
        : ctBytes;
    final stages = <(String, String, Color)>[
      ('Plaintext (sender)', m.text, yc.text),
      ('UTF-8 encoding', '${utf8.encode(m.text).length} bytes', yc.text2),
      ('Sequence number', '${ins.seq}', yc.text2),
      ('Nonce (12 bytes)', _bytes(ins.nonce), yc.crypt),
      ('Associated data (AAD)', _bytes(ins.aad), yc.crypt),
      ('AES-256-GCM encryption', '${ins.keyLabel} · ${cipherOnly.length} bytes', yc.primary),
      ('Ciphertext', _bytes(cipherOnly), yc.text2),
      ('Authentication tag (16 B)', _bytes(ins.tag), yc.crypt),
      ('Network transmission', '${ctBytes.length + ins.nonce.length} bytes on wire', yc.network),
      ('Authentication + replay check', 'GCM tag + seq verified', YS.success),
      ('Decryption (receiver)', m.kind == MsgKind.mine ? 'mirrored on peer' : m.text, yc.text),
    ];
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(children: [
          Expanded(
            child: Text('Encryption lifecycle',
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold, color: yc.text)),
          ),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Base64')),
              ButtonSegment(value: true, label: Text('Hex')),
            ],
            selected: {_hex},
            onSelectionChanged: (s) => setState(() => _hex = s.first),
          ),
        ]),
        const SizedBox(height: 6),
        Text('Encoding (Base64/Hex) is not encryption — it only represents bytes as text.',
            style: TextStyle(fontSize: 11, color: yc.text2)),
        const SizedBox(height: 16),
        ...stages.map((s) => _pipelineRow(yc, s.$1, s.$2, s.$3)),
        const SizedBox(height: 20),
        Text('Perspectives',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.bold, color: yc.text)),
        const SizedBox(height: 8),
        SegmentedButton<int>(
          segments: const [
            ButtonSegment(value: 0, label: Text('Sender')),
            ButtonSegment(value: 1, label: Text('Relay')),
            ButtonSegment(value: 2, label: Text('Receiver')),
          ],
          selected: {_perspective},
          onSelectionChanged: (s) => setState(() => _perspective = s.first),
        ),
        const SizedBox(height: 12),
        _perspectiveCard(yc, ins, m),
      ],
    );
  }

  Widget _pipelineRow(YColor yc, String label, String value, Color color) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: yc.elevated,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: yc.border),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(width: 6, height: 6, margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 12),
        SizedBox(
            width: 190,
            child: Text(label,
                style: TextStyle(fontSize: 12, color: yc.text2))),
        Expanded(child: _monoScroll(value, size: 11, color: yc.text)),
      ]),
    );
  }

  Widget _perspectiveCard(YColor yc, MessageInspector ins, ChatMessage m) {
    final ct = ins.ciphertextB64;
    final preview = ct.length > 64 ? '${ct.substring(0, 64)}…' : ct;
    final rows = switch (_perspective) {
      1 => [
          ('Routing from → to', 'sender → receiver'),
          ('Message type', 'msg'),
          ('Sequence', '${ins.seq}'),
          ('Nonce', previewLength(ins.nonce)),
          ('Ciphertext (base64)', preview),
          ('Payload size', '${unb64(ct).length} bytes'),
          ('Plaintext', 'NOT AVAILABLE to relay'),
        ],
      _ => [
          ('Plaintext', m.text),
          ('Encryption', 'AES-256-GCM (${ins.keyLabel})'),
          ('Ciphertext (base64)', preview),
          ('Auth tag', previewLength(ins.tag)),
          ('Verification', _perspective == 0 ? 'produced' : 'verified ✓'),
          ('Replay check', 'seq ${ins.seq} accepted'),
        ],
    };
    final label = _perspective == 1
        ? 'Relay sees only ciphertext and public metadata.'
        : _perspective == 0
            ? 'Sender holds plaintext and the send key — private.'
            : 'Receiver decrypts with the matching key — private.';
    return _panel(context, child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11, color: yc.text2)),
        const SizedBox(height: 10),
        ...rows.map((r) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(
                    width: 150,
                    child: Text(r.$1,
                        style: TextStyle(fontSize: 11, color: yc.text2))),
                Expanded(child: _monoScroll(r.$2, size: 11, color: yc.text)),
              ]),
            )),
      ],
    ));
  }

  String previewLength(List<int> b) {
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return h.length > 16 ? '${h.substring(0, 16)}…' : h;
  }
}

// ---------------------------------------------------------------------------
// Security Lab
// ---------------------------------------------------------------------------
class LabView extends StatefulWidget {
  const LabView({super.key, required this.c});
  final RelayController c;
  @override
  State<LabView> createState() => _LabViewState();
}

class _LabViewState extends State<LabView> {
  RelayController get c => widget.c;

  final _experiments = const [
    ('Tampering', 'tamper', 'Modify ciphertext in transit',
        'The relay flips one ciphertext bit. GCM authentication must reject it.'),
    ('Replay', 'replay', 'Deliver a message twice',
        'The relay duplicates a message. Sequence + last-seen must reject the duplicate.'),
    ('Man-in-the-middle', 'mitm', 'Substitute the handshake key',
        'The relay swaps the ephemeral key. The signature check must fail.'),
  ];

  void _run(String mode) {
    c.setAttack(mode);
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final observed = c.events.where((e) =>
        e.ok == false &&
        ['REPLAY_REJECTED', 'AUTHENTICATION_FAILED', 'SIGNATURE_REJECTED',
         'HANDSHAKE_REJECTED', 'CONNECTION_REJECTED', 'APPROVAL_REJECTED']
            .contains(e.type)).toList();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(children: [
          Icon(Icons.science, size: 18, color: yc.primary),
          const SizedBox(width: 10),
          Text('Security Lab',
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold, color: yc.text)),
          const Spacer(),
          _tag('mode: ${c.attackMode.isEmpty ? "off" : c.attackMode}',
              c.attackMode.isEmpty ? yc.text2 : YS.error),
        ]),
        const SizedBox(height: 6),
        Text(
            'Run a controlled attack against the local relay and observe the real client response. '
            'These toggles only affect this local lab relay — never normal global messaging.',
            style: TextStyle(fontSize: 12, color: yc.text2)),
        const SizedBox(height: 16),
        Wrap(spacing: 14, runSpacing: 14, children: [
          for (final e in _experiments)
            SizedBox(
              width: 320,
              child: _panel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text(e.$1,
                              style: TextStyle(
                                  fontWeight: FontWeight.bold, color: yc.text))),
                      if (c.attackMode == e.$2) _tag('ACTIVE', YS.error),
                    ]),
                    const SizedBox(height: 6),
                    Text(e.$3,
                        style: TextStyle(fontSize: 12, color: yc.text2)),
                    const SizedBox(height: 6),
                    Text(e.$4,
                        style: TextStyle(fontSize: 11, color: yc.text2, height: 1.4)),
                    const SizedBox(height: 12),
                    Row(children: [
                      FilledButton.tonal(
                          onPressed: () => _run(e.$2),
                          child: const Text('Run simulation')),
                      const SizedBox(width: 8),
                      if (c.attackMode == e.$2)
                        TextButton(
                            onPressed: () => _run(''),
                            child: const Text('Off')),
                    ]),
                    if (c.attackMode == e.$2)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                            'Active. Send a message from a secure session to see the real rejection.',
                            style: TextStyle(fontSize: 10, color: YS.warning)),
                      ),
                  ],
                ),
              ),
            ),
        ]),
        const SizedBox(height: 22),
        Text('Observed results (real events)',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.bold, color: yc.text)),
        const SizedBox(height: 8),
        if (observed.isEmpty)
          Text('No rejections observed yet. Enable a mode while two clients are connected and send a message.',
              style: TextStyle(color: yc.text2, fontSize: 12))
        else
          ...observed.reversed.take(40).map((e) => Card(
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.gpp_bad, color: YS.error, size: 18),
                  title: Text(e.summary, style: const TextStyle(fontSize: 12)),
                  subtitle: Text('${e.type} · ${e.phase}',
                      style: TextStyle(fontSize: 10, color: yc.text2)),
                  trailing: _tag('PASS', YS.success),
                ),
              )),
        const SizedBox(height: 12),
        Text(
            'Assessment: a rejected attack is a PASS. If an attack succeeds under this threat model it is a FAIL and must be investigated.',
            style: TextStyle(fontSize: 11, color: yc.text2)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Network Observatory
// ---------------------------------------------------------------------------
class _Packet {
  final bool outgoing;
  final String raw;
  final Map<String, dynamic>? json;
  _Packet(this.outgoing, this.raw, this.json);
}

class ObservatoryView extends StatefulWidget {
  const ObservatoryView({super.key, required this.c});
  final RelayController c;
  @override
  State<ObservatoryView> createState() => _ObservatoryViewState();
}

class _ObservatoryViewState extends State<ObservatoryView> {
  String _query = '';
  bool _paused = false;
  List<_Packet> _packets = [];
  int _seen = 0;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_ingest);
    _ingest();
  }

  @override
  void dispose() {
    c.removeListener(_ingest);
    super.dispose();
  }

  void _ingest() {
    if (_paused) return;
    if (c.wireLog.length == _seen) return;
    final fresh = c.wireLog.sublist(_seen);
    _seen = c.wireLog.length;
    for (final line in fresh) {
      final outgoing = line.startsWith('→');
      final body = line.replaceFirst(RegExp(r'^[→←]\s*'), '');
      Map<String, dynamic>? j;
      try {
        j = jsonDecode(body) as Map<String, dynamic>;
      } catch (_) {}
      _packets.add(_Packet(outgoing, body, j));
    }
    if (mounted) setState(() {});
  }

  String get _port =>
      c.serverAddr.contains(':') ? c.serverAddr.split(':').last : '7001';

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final filtered = _packets.where((p) {
      if (_query.isEmpty) return true;
      return p.raw.toLowerCase().contains(_query.toLowerCase());
    }).toList();
    return LayoutBuilder(builder: (ctx, box) {
      final wide = box.maxWidth >= 1000;
      return Row(
        children: [
          Expanded(child: _main(yc, filtered, wiresharkButton: !wide)),
          if (wide) ...[
            VerticalDivider(width: 1, color: yc.border),
            SizedBox(width: 300, child: _wireshark(yc)),
          ],
        ],
      );
    });
  }

  void _openWireshark(YColor yc) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.8,
          child: _wireshark(yc),
        ),
      ),
    );
  }

  Widget _main(YColor yc, List<_Packet> filtered,
      {required bool wiresharkButton}) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(children: [
          Row(children: [
            Icon(Icons.radar, size: 18, color: yc.primary),
            const SizedBox(width: 8),
            Flexible(
              child: Text('Network Observatory',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: yc.text)),
            ),
            const SizedBox(width: 8),
            _tag('app layer', yc.network),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                    hintText: 'Search packets…',
                    prefixIcon: Icon(Icons.search, size: 16)),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
                tooltip: _paused ? 'Resume' : 'Pause',
                onPressed: () => setState(() => _paused = !_paused),
                icon: Icon(_paused ? Icons.play_arrow : Icons.pause,
                    color: yc.text2)),
            IconButton(
                tooltip: 'Clear shown history',
                onPressed: () => setState(() {
                      _packets = [];
                      _seen = c.wireLog.length;
                    }),
                icon: Icon(Icons.clear_all, color: yc.text2)),
            if (wiresharkButton)
              IconButton(
                  tooltip: 'Wireshark helper',
                  onPressed: () => _openWireshark(yc),
                  icon: Icon(Icons.wifi_tethering, color: yc.network)),
          ]),
        ]),
      ),
      Divider(color: yc.border),
      Expanded(
        child: filtered.isEmpty
            ? Center(
                child: Text('No packets yet. Connect and send a message.',
                    style: TextStyle(color: yc.text2)))
            : ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: filtered.length,
                itemBuilder: (_, i) {
                  final p = filtered.reversed.elementAt(i);
                  final type = p.json?['type'] ?? '?';
                  final from = p.json?['from'] ?? '';
                  final to = p.json?['to'] ?? '';
                  return Card(
                    child: ExpansionTile(
                      leading: Icon(
                          p.outgoing ? Icons.north_east : Icons.south_west,
                          size: 16,
                          color: p.outgoing ? yc.network : yc.crypt),
                      title: Text('$type  $from → $to',
                          style: TextStyle(fontSize: 12, color: yc.text)),
                      subtitle: Text('${p.raw.length} bytes',
                          style: TextStyle(fontSize: 10, color: yc.text2)),
                      childrenPadding:
                          const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      expandedCrossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _monoScroll(p.raw, size: 10, color: yc.text2),
                        const SizedBox(height: 8),
                        Row(children: [
                          TextButton.icon(
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: p.raw));
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Copied')));
                              },
                              icon: const Icon(Icons.copy, size: 14),
                              label: const Text('Copy public data')),
                        ]),
                      ],
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  Widget _wireshark(YColor yc) {
    final filter = 'tcp.port == $_port';
    final os = Theme.of(context).platform;
    final iface = os == TargetPlatform.macOS ? 'lo0' : (os == TargetPlatform.linux ? 'lo' : 'loopback (Npcap)');
    final cmd = os == TargetPlatform.macOS
        ? 'sudo tcpdump -i lo0 -A tcp port $_port'
        : os == TargetPlatform.linux
            ? 'sudo tcpdump -i lo -A tcp port $_port'
            : 'Wireshark → loopback adapter';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('Wireshark verification',
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.bold, color: yc.text)),
        const SizedBox(height: 8),
        Text('Independent proof that only ciphertext crosses the network.',
            style: TextStyle(fontSize: 12, color: yc.text2)),
        const SizedBox(height: 16),
        _wsRow('Relay', c.serverAddr, yc),
        _wsRow('Port', _port, yc),
        _wsRow('Transport', 'TCP', yc),
        _wsRow('Interface', iface, yc),
        const SizedBox(height: 10),
        Text('Display filter', style: TextStyle(fontSize: 11, color: yc.text2)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: yc.elevated,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: yc.border)),
          child: Row(children: [
            Expanded(child: _mono(filter, size: 12)),
            IconButton(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: filter));
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Filter copied')));
                },
                icon: const Icon(Icons.copy, size: 14)),
          ]),
        ),
        const SizedBox(height: 10),
        Text('Capture command', style: TextStyle(fontSize: 11, color: yc.text2)),
        _monoScroll(cmd, size: 11, color: yc.text),
        const SizedBox(height: 14),
        Text(
            'What observers still see: IPs, ports, packet sizes, timing, public handshake data and encrypted payloads. '
            'They do not see message text or secret keys. Wireshark supports confidentiality; it is not a complete proof of security.',
            style: TextStyle(fontSize: 11, color: yc.text2, height: 1.4)),
      ],
    );
  }

  Widget _wsRow(String k, String v, YColor yc) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(k, style: TextStyle(fontSize: 11, color: yc.text2)),
          Flexible(child: _mono(v, size: 11, color: yc.text)),
        ]),
      );
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------
class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.c,
    required this.dark,
    required this.onTheme,
    required this.reduceMotion,
    required this.onReduceMotion,
  });
  final RelayController c;
  final bool dark;
  final ValueChanged<ThemeMode> onTheme;
  final bool reduceMotion;
  final ValueChanged<bool> onReduceMotion;
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final peer = TextEditingController();
  final key = TextEditingController();
  final relay = TextEditingController();

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    relay.text = c.serverAddr;
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(children: [
          Icon(Icons.settings, size: 18, color: yc.primary),
          const SizedBox(width: 10),
          Text('Settings',
              style: TextStyle(
                  fontSize: 16, fontWeight: FontWeight.bold, color: yc.text)),
        ]),
        const SizedBox(height: 16),
        _panel(context, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Identity', style: TextStyle(fontWeight: FontWeight.bold, color: yc.text)),
            const SizedBox(height: 8),
            Row(children: [
              _tag(c.myId, yc.crypt),
              const SizedBox(width: 8),
              Expanded(child: _mono(c.identity?.fingerprint ?? '', size: 11, color: yc.text2)),
            ]),
            const SizedBox(height: 8),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Public key',
                      style: TextStyle(fontSize: 11, color: yc.text2)),
                  _monoScroll(b64(c.identity?.publicKey ?? const []),
                      size: 10, color: yc.text),
                ]),
              ),
              const SizedBox(width: 12),
              if (c.identity != null)
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                      color: Colors.white, borderRadius: BorderRadius.circular(8)),
                  child: QrImageView(
                      data: b64(c.identity!.publicKey), size: 84),
                ),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(
                        text: b64(c.identity?.publicKey ?? const [])));
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Public key copied')));
                  },
                  icon: const Icon(Icons.copy, size: 14),
                  label: const Text('Copy public key')),
              OutlinedButton.icon(
                  onPressed: c.signOut,
                  icon: const Icon(Icons.switch_account, size: 14),
                  label: const Text('Switch identity')),
            ]),
          ],
        )),
        const SizedBox(height: 14),
        _panel(context, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Trusted contacts',
                style: TextStyle(fontWeight: FontWeight.bold, color: yc.text)),
            const SizedBox(height: 8),
            if (c.contacts.isEmpty)
              Text('None yet.', style: TextStyle(fontSize: 12, color: yc.text2)),
            ...c.contacts.entries.map((e) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      c.verifiedPeers.contains(e.key)
                          ? Icons.verified_user
                          : Icons.person_outline,
                      size: 16,
                      color: c.verifiedPeers.contains(e.key)
                          ? YS.success
                          : yc.text2),
                  title: Text(e.key, style: TextStyle(color: yc.text, fontSize: 13)),
                  subtitle: _mono(fingerprintOf(e.value), size: 9, color: yc.text2),
                )),
            const Divider(height: 20),
            Row(children: [
              Expanded(
                  child: TextField(
                      controller: peer,
                      decoration: const InputDecoration(labelText: 'Peer ID'))),
              const SizedBox(width: 8),
              Expanded(
                  flex: 2,
                  child: TextField(
                      controller: key,
                      decoration:
                          const InputDecoration(labelText: 'Peer public key (base64)'))),
              const SizedBox(width: 8),
              FilledButton(
                  onPressed: () async {
                    try {
                      await c.addContact(peer.text, key.text);
                      peer.clear();
                      key.clear();
                      setState(() {});
                    } catch (e) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text('$e')));
                    }
                  },
                  child: const Text('Add')),
            ]),
          ],
        )),
        const SizedBox(height: 14),
        _panel(context, child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Appearance',
                  style: TextStyle(fontWeight: FontWeight.bold, color: yc.text)),
              const SizedBox(height: 8),
              Row(children: [
                Text('Theme', style: TextStyle(color: yc.text2, fontSize: 12)),
                const SizedBox(width: 12),
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, label: Text('Dark')),
                    ButtonSegment(value: false, label: Text('Light')),
                  ],
                  selected: {widget.dark},
                  onSelectionChanged: (s) =>
                      widget.onTheme(s.first ? ThemeMode.dark : ThemeMode.light),
                ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Text('Reduce motion',
                    style: TextStyle(color: yc.text2, fontSize: 12)),
                const SizedBox(width: 12),
                Switch(
                    value: widget.reduceMotion,
                    onChanged: widget.onReduceMotion),
              ]),
            ]),
          ),
        ])),
        const SizedBox(height: 14),
        _panel(context, child: Row(children: [
          Expanded(
            child: TextField(
              controller: relay,
              decoration: const InputDecoration(labelText: 'Relay host:port'),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
              onPressed: () {
                c.serverAddr = relay.text;
                setState(() {});
                ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Relay address saved')));
              },
              child: const Text('Save')),
        ])),
        const SizedBox(height: 14),
        _panel(context, child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const BrandMark(size: 22),
              const SizedBox(width: 8),
              Text('About YapSafe',
                  style: TextStyle(fontWeight: FontWeight.bold, color: yc.text)),
            ]),
            const SizedBox(height: 8),
            Text('YapSafe V2 — interactive educational E2E messenger.\n'
                'X25519 · Ed25519 · HKDF-SHA256 · AES-256-GCM · replay protection.',
                style: TextStyle(fontSize: 12, color: yc.text2, height: 1.4)),
            const SizedBox(height: 6),
            Text(
                'Educational prototype — not audited, not production-grade. Metadata is not protected.',
                style: TextStyle(fontSize: 11, color: YS.warning)),
          ],
        )),
      ],
    );
  }
}
