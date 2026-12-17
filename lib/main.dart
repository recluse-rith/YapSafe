import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'crypto/ys_crypto.dart';
import 'relay/relay_controller.dart';
import 'ui/branding.dart';
import 'ui/theme.dart';

const XTypeGroup _allowedFileTypes = XTypeGroup(
  label: 'Allowed files (PDF, PNG, JPG, JPEG, TXT)',
  extensions: ['pdf', 'png', 'jpg', 'jpeg', 'txt'],
);

Future<XFile?> _nativePickFile() =>
    openFile(acceptedTypeGroups: const [_allowedFileTypes]);

Future<String?> _nativePickSaveLocation(String suggestedName) async {
  final location = await getSaveLocation(
    suggestedName: suggestedName,
    acceptedTypeGroups: const [_allowedFileTypes],
  );
  return location?.path;
}

/// Injectable file-dialog hooks (overridden in widget tests).
Future<XFile?> Function() openFilePicker = _nativePickFile;
Future<String?> Function(String suggestedName) saveFileLocationPicker =
    _nativePickSaveLocation;

String _fileExtension(String? name) {
  final safe = (name ?? '').trim();
  final dot = safe.lastIndexOf('.');
  if (dot <= 0 || dot == safe.length - 1) return '';
  return safe.substring(dot + 1).toLowerCase();
}

String _fileTypeLabel(String? name) {
  switch (_fileExtension(name)) {
    case 'pdf':
      return 'PDF document';
    case 'png':
      return 'PNG image';
    case 'jpg':
    case 'jpeg':
      return 'JPEG image';
    case 'txt':
      return 'Plain text';
    default:
      return 'File';
  }
}

String _fileSizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes bytes';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB ($bytes bytes)';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB ($bytes bytes)';
}

void main() => runApp(const YapSafeApp());

class YapSafeApp extends StatefulWidget {
  const YapSafeApp({super.key});
  @override
  State<YapSafeApp> createState() => _YapSafeAppState();
}

class _YapSafeAppState extends State<YapSafeApp> {
  final RelayController c = RelayController();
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
    // Keep the brand splash visible long enough to read the logo.
    const minReveal = Duration(seconds: 3);
    if (elapsed < minReveal) await Future<void>.delayed(minReveal - elapsed);
    if (mounted) setState(() => ready = true);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'YapSafe',
      debugShowCheckedModeBanner: false,
      theme: YS.theme(Brightness.dark),
      themeMode: ThemeMode.dark,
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
                  onReduceMotion: (v) => setState(() => reduceMotion = v),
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
            const BrandLogo(size: 150, showWordmark: false),
            const SizedBox(height: 18),
            Text(
              'See the science behind secure communication.',
              style: TextStyle(color: yc.text2, fontSize: 14),
            ),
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

String initialIdentityId({String? profile}) {
  final value = (profile ?? Platform.environment['YAPSAFE_PROFILE'] ?? '')
      .trim();
  return value.isEmpty ? 'alice' : value;
}

class _IdentityGateState extends State<_IdentityGate> {
  final idCtrl = TextEditingController(text: initialIdentityId());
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
                    const Center(
                      child: BrandLogo(size: 96, showWordmark: false),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Welcome to YapSafe',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: yc.text,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'You are your key. No phone number, no account.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: yc.text2, fontSize: 13),
                    ),
                    const SizedBox(height: 24),
                    if (c.storedIdentities.isNotEmpty) ...[
                      Text(
                        'Choose an identity',
                        style: TextStyle(color: yc.text2, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                      ...c.storedIdentities.keys.map(
                        (id) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: ListTile(
                            tileColor: yc.elevated,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            leading: Icon(Icons.key, color: yc.primary),
                            title: Text(id),
                            subtitle: const Text('Ed25519 identity'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => c.selectIdentity(id),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        '▸ or create a new identity',
                        style: TextStyle(color: yc.text2, fontSize: 12),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: idCtrl,
                      decoration: const InputDecoration(
                        labelText: 'New user ID',
                      ),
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
// Main shell — two sections: Chats and Security Center
// ---------------------------------------------------------------------------
class MainShell extends StatefulWidget {
  const MainShell({
    super.key,
    required this.c,
    required this.reduceMotion,
    required this.onReduceMotion,
  });
  final RelayController c;
  final bool reduceMotion;
  final ValueChanged<bool> onReduceMotion;
  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _section = 0; // 0 Chats, 1 Security Center
  String? _askedReqId;
  String? _askedChangePeer;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_maybeShowDialogs);
  }

  @override
  void dispose() {
    c.removeListener(_maybeShowDialogs);
    super.dispose();
  }

  void _maybeShowDialogs() {
    final req = c.incomingRequest;
    if (req != null && _askedReqId != req.requestId) {
      _askedReqId = req.requestId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showRequestDialog(req);
      });
    }
    final changed = c.identityChangePeer;
    if (changed != null && _askedChangePeer != changed) {
      _askedChangePeer = changed;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showIdentityChangeDialog();
      });
    }
    if (changed == null) _askedChangePeer = null;
  }

  void _showRequestDialog(IncomingRequest req) {
    final yc = context.yc;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Incoming connection request'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${req.from} wants to open a secure session.'),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Icon(
                      req.peerVerified
                          ? Icons.verified_user
                          : Icons.warning_amber,
                      size: 16,
                      color: req.peerVerified ? YS.success : YS.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        req.peerVerified
                            ? 'Identity verified (fingerprint pinned)'
                            : 'Identity NOT verified yet',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Fingerprint',
                  style: TextStyle(fontSize: 12, color: yc.text2),
                ),
                SelectableText(
                  req.fingerprint,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 14),
                ),
                const SizedBox(height: 10),
                Text(
                  'Request signature: ${req.signatureValid ? "valid" : "INVALID"}',
                  style: TextStyle(
                    color: req.signatureValid ? yc.text2 : YS.error,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  req.peerVerified
                      ? 'Approving authorizes this session only. It is separate from identity verification.'
                      : 'Approving a connection does NOT verify the identity. Compare this fingerprint out of band to rule out a man-in-the-middle.',
                  style: TextStyle(fontSize: 12, color: yc.text2),
                ),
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
            child: const Text('Reject'),
          ),
          FilledButton(
            onPressed: () {
              c.acceptRequest();
              Navigator.pop(ctx);
            },
            child: const Text('Accept connection'),
          ),
        ],
      ),
    );
  }

  void _showIdentityChangeDialog() {
    final peer = c.identityChangePeer;
    if (peer == null) return;
    final yc = context.yc;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Identity has changed'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The relay returned a different public key for "$peer". '
                  'This can be a key rotation — or an attack.',
                ),
                const SizedBox(height: 14),
                Text(
                  'Previously pinned fingerprint',
                  style: TextStyle(fontSize: 12, color: yc.text2),
                ),
                SelectableText(
                  c.identityChangeOldFingerprint ?? '—',
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
                const SizedBox(height: 10),
                Text(
                  'Newly presented fingerprint',
                  style: TextStyle(fontSize: 12, color: yc.text2),
                ),
                SelectableText(
                  c.identityChangeNewFingerprint ?? '—',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: YS.warning,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'The new key will NOT replace the pinned identity until you explicitly verify this fingerprint on another channel.',
                  style: TextStyle(fontSize: 12, color: YS.warning),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              c.rejectIdentityChange();
              Navigator.pop(ctx);
            },
            child: const Text('Reject new key'),
          ),
          FilledButton(
            onPressed: () async {
              await c.trustReplacementKey();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('I verified the new fingerprint'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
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
              Expanded(
                // IndexedStack keeps each section alive, so returning to Chats
                // does not replay a completed handshake.
                child: IndexedStack(
                  index: _section,
                  children: [
                    ChatView(c: c, reduceMotion: widget.reduceMotion),
                    SecurityCenterView(
                      c: c,
                      reduceMotion: widget.reduceMotion,
                      onReduceMotion: widget.onReduceMotion,
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Sidebar — two navigation sections (Chats, Security Center)
// ---------------------------------------------------------------------------
class _Sidebar extends StatelessWidget {
  const _Sidebar({
    required this.c,
    required this.section,
    required this.onSelect,
    this.compact = false,
  });
  final RelayController c;
  final int section;
  final ValueChanged<int> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    const items = [
      (Icons.chat_bubble_outline, Icons.chat_bubble, 'Chats'),
      (Icons.shield_outlined, Icons.shield, 'Security Center'),
    ];
    return Container(
      width: compact ? 76 : 250,
      color: yc.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              compact ? 0 : 16,
              18,
              compact ? 0 : 16,
              10,
            ),
            child: compact
                ? const Center(child: BrandMark(size: 30))
                : Row(
                    children: [
                      const BrandMark(size: 30),
                      const SizedBox(width: 10),
                      Text(
                        'YapSafe',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: yc.text,
                        ),
                      ),
                    ],
                  ),
          ),
          Divider(color: yc.border),
          Expanded(
            child: ListView(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 10 : 8,
                vertical: 8,
              ),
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
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Icon(
                                    section == i ? items[i].$2 : items[i].$1,
                                    size: 20,
                                    color: section == i ? yc.primary : yc.text2,
                                  ),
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
              child: Column(
                children: [
                  Icon(
                    c.secure ? Icons.lock : Icons.lock_open,
                    size: 15,
                    color: c.secure ? YS.success : YS.warning,
                  ),
                  const SizedBox(height: 6),
                  Icon(
                    c.connected ? Icons.cloud_done : Icons.cloud_off,
                    size: 15,
                    color: c.connected ? YS.success : yc.text2,
                  ),
                ],
              ),
            )
          else
            _SidebarStatus(c: c),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });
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
          child: Row(
            children: [
              Icon(icon, size: 18, color: selected ? yc.primary : yc.text2),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected ? yc.primary : yc.text2,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ],
          ),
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
      child: Row(
        children: [
          Icon(i, size: 14, color: col),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: yc.text2),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          line(
            Icons.person_outline,
            c.myId.isEmpty ? 'no identity' : c.myId,
            yc.crypt,
          ),
          line(
            c.connected ? Icons.cloud_done : Icons.cloud_off,
            c.connected ? 'relay connected' : 'relay offline',
            c.connected ? YS.success : yc.text2,
          ),
          if (c.peerId.isNotEmpty)
            line(Icons.people_outline, 'peer: ${c.peerId}', yc.network),
          line(
            c.secure ? Icons.lock : Icons.lock_open,
            c.secure ? 'secure session' : 'no secure session',
            c.secure ? YS.success : YS.warning,
          ),
        ],
      ),
    );
  }
}

// Reusable bits
Widget _panel(
  BuildContext context, {
  required Widget child,
  EdgeInsets? padding,
}) {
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

Widget _mono(String s, {double size = 12, Color? color}) => SelectableText(
  s,
  style: TextStyle(fontFamily: 'monospace', fontSize: size, color: color),
);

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
// Secure Chat — integrated connection experience
// ---------------------------------------------------------------------------
class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.c, required this.reduceMotion});
  final RelayController c;
  final bool reduceMotion;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final serverCtrl = TextEditingController();
  final peerCtrl = TextEditingController();
  final inputCtrl = TextEditingController();
  final scroll = ScrollController();
  bool showSessionPanel = true;
  bool _disappearingMode = false;
  bool _atBottom = true;
  bool _pickingFile = false;

  // Progressive handshake presentation
  bool _vizDone = false;
  int _attemptStart = 0;
  int _lastGen = 0;
  String? _lastIncomingReqId;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    serverCtrl.text = c.serverAddr;
    peerCtrl.text = c.suggestedPeer;
    _lastGen = c.sessionGeneration;
    _vizDone = widget.reduceMotion && c.secure;
    scroll.addListener(_onScroll);
    c.addListener(_onChange);
  }

  void _onScroll() {
    if (!scroll.hasClients) return;
    final atBottom =
        scroll.position.pixels >= scroll.position.maxScrollExtent - 60;
    if (atBottom != _atBottom) {
      setState(() => _atBottom = atBottom);
    }
    if (atBottom && (c.unreadCounts[c.peerId] ?? 0) > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) c.clearUnread();
      });
    }
  }

  void _scrollToNewest() {
    if (scroll.hasClients) {
      scroll.jumpTo(scroll.position.maxScrollExtent);
    }
    c.clearUnread();
    if (mounted) setState(() => _atBottom = true);
  }

  @override
  void dispose() {
    scroll.removeListener(_onScroll);
    c.removeListener(_onChange);
    serverCtrl.dispose();
    peerCtrl.dispose();
    inputCtrl.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _onChange() {
    if (c.sessionGeneration != _lastGen) {
      _lastGen = c.sessionGeneration;
      // New authenticated session: the visualisation must complete first.
      _vizDone = widget.reduceMotion;
    }
    final req = c.incomingRequest;
    if (req != null && req.requestId != _lastIncomingReqId) {
      _lastIncomingReqId = req.requestId;
      final idx = c.events.indexWhere(
        (e) =>
            e.type == 'CONNECTION_REQUEST_RECEIVED' &&
            e.data['request_id'] == req.requestId,
      );
      _attemptStart = idx < 0 ? 0 : idx;
      _vizDone = widget.reduceMotion;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (scroll.hasClients && _vizDone && _atBottom) {
        scroll.jumpTo(scroll.position.maxScrollExtent);
        if ((c.unreadCounts[c.peerId] ?? 0) > 0) c.clearUnread();
      }
      setState(() {});
    });
  }

  Future<void> _connect() async {
    try {
      await c.connect(server: serverCtrl.text);
      _attemptStart = 0;
      _vizDone = false;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Connection failed: $e')));
      }
    }
  }

  Future<void> _request(String peer) async {
    final p = peer.trim();
    if (p.isEmpty) return;
    _attemptStart = c.events.length;
    _vizDone = false;
    try {
      await c.requestSession(p);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    }
  }

  Future<void> _endSession() async {
    final keep = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End session'),
        content: const Text(
          'End the cryptographic session now. History is kept in RAM only until '
          'the app exits; the peer independently chooses whether to keep or '
          'delete their copy.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('End & Delete History'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('End & Keep History'),
          ),
        ],
      ),
    );
    if (keep == null || !mounted) return;
    await c.endSession(keepHistory: keep);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          keep
              ? 'Session ended. History kept in RAM until app exit.'
              : 'Session ended. History deleted.',
        ),
      ),
    );
  }

  void _send() {
    final text = inputCtrl.text;
    final disappearing = _disappearingMode;
    c.sendText(text, disappearing: disappearing);
    inputCtrl.clear();
    if (disappearing) setState(() => _disappearingMode = false);
  }

  Future<void> _saveFile(ChatMessage m) async {
    try {
      final dest = await saveFileLocationPicker(m.fileName ?? 'file');
      if (!mounted || dest == null || dest.trim().isEmpty) return;
      await c.saveReceivedFile(m.msgId, dest);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Save failed: $e')));
      }
    }
  }

  void _showInspector(ChatMessage m) {
    showDialog(
      context: context,
      builder: (_) => MessageInspectorDialog(message: m),
    );
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final showContactsPanel = w >= 900;
        final showRightPanel = w >= 1280 && showSessionPanel;
        return Row(
          children: [
            if (showContactsPanel) ...[
              SizedBox(
                width: w >= 1600 ? 310 : 260,
                child: _contactsPanel(context, yc),
              ),
              VerticalDivider(width: 1, color: yc.border),
            ],
            Expanded(
              child: _conversation(
                context,
                yc,
                onContacts: showContactsPanel
                    ? null
                    : () => _sheet(
                        context,
                        'Relay & contacts',
                        _contactsPanel(context, yc),
                      ),
                onSession: showRightPanel
                    ? null
                    : () => _sheet(
                        context,
                        'Session',
                        _sessionPanel(context, yc),
                      ),
              ),
            ),
            if (showRightPanel) ...[
              VerticalDivider(width: 1, color: yc.border),
              SizedBox(width: 300, child: _sessionPanel(context, yc)),
            ],
          ],
        );
      },
    );
  }

  void _sheet(BuildContext context, String title, Widget child) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(ctx).size.height * 0.78,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }

  Widget _contactsPanel(BuildContext context, YColor yc) {
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Row(
          children: [
            _tag('relay', c.connected ? YS.success : yc.text2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                c.connected ? 'Connected to ${c.serverAddr}' : 'Not connected',
                style: TextStyle(fontSize: 11, color: yc.text2),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: serverCtrl,
          enabled: !c.connected,
          decoration: const InputDecoration(
            labelText: 'Relay host:port',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            if (c.connected)
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: c.disconnect,
                  icon: const Icon(Icons.link_off, size: 16),
                  label: const Text('Disconnect relay'),
                ),
              )
            else
              Expanded(
                child: FilledButton.icon(
                  onPressed: _connect,
                  icon: const Icon(Icons.link, size: 16),
                  label: const Text('Connect to relay'),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        Text(
          'YOUR IDENTITY',
          style: TextStyle(fontSize: 10, color: yc.text2, letterSpacing: 1),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(Icons.vpn_key, size: 15, color: yc.crypt),
            const SizedBox(width: 6),
            Text(
              c.myId,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: yc.text,
                fontSize: 13,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        _monoScroll(c.identity?.fingerprint ?? '', size: 10, color: yc.text2),
        const SizedBox(height: 16),
        Text(
          'START A CONVERSATION',
          style: TextStyle(fontSize: 10, color: yc.text2, letterSpacing: 1),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: peerCtrl,
          decoration: const InputDecoration(
            labelText: 'Peer ID',
            hintText: 'e.g. bob',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: c.connected && !c.secure
              ? () => _request(peerCtrl.text)
              : null,
          icon: const Icon(Icons.lock_outline, size: 16),
          label: const Text('Request secure session'),
        ),
        if (c.secure)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'A secure session is active. End it first to start another.',
              style: TextStyle(fontSize: 10, color: yc.text2),
            ),
          ),
        const SizedBox(height: 18),
        Text(
          'ACTIVE ON RELAY',
          style: TextStyle(fontSize: 10, color: yc.text2, letterSpacing: 1),
        ),
        const SizedBox(height: 6),
        if (!c.connected)
          Text(
            'Connect to the relay to see who is active.',
            style: TextStyle(fontSize: 11, color: yc.text2),
          )
        else if (c.onlinePeers.isEmpty)
          Text(
            'Nobody else is connected right now.',
            style: TextStyle(fontSize: 11, color: yc.text2),
          )
        else
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final peer in c.onlinePeers) _tag('● $peer', YS.success),
            ],
          ),
        const SizedBox(height: 18),
        Text(
          'TRUSTED CONTACTS',
          style: TextStyle(fontSize: 10, color: yc.text2, letterSpacing: 1),
        ),
        const SizedBox(height: 6),
        if (c.contacts.isEmpty)
          Text(
            'None yet — request a session by peer ID.',
            style: TextStyle(fontSize: 12, color: yc.text2),
          ),
        ...c.contacts.entries.map((e) {
          final verified = c.verifiedPeers.contains(e.key);
          final isPeer = c.peerId == e.key;
          return ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            selected: isPeer,
            selectedTileColor: yc.primary.withValues(alpha: 0.08),
            leading: Icon(
              verified ? Icons.verified_user : Icons.person_outline,
              size: 18,
              color: verified ? YS.success : yc.text2,
            ),
            title: Text(e.key, style: TextStyle(color: yc.text, fontSize: 13)),
            subtitle: _mono(
              fingerprintOf(e.value).split(' ').first,
              size: 9,
              color: yc.text2,
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if ((c.unreadCounts[e.key] ?? 0) > 0) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: YS.warning,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${c.unreadCounts[e.key]}',
                      style: const TextStyle(
                        fontSize: 10,
                        color: Colors.black,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                ],
                Icon(
                  Icons.circle,
                  size: 8,
                  color: c.onlinePeers.contains(e.key) ? YS.success : yc.text2,
                ),
                const SizedBox(width: 5),
                Text(
                  c.onlinePeers.contains(e.key) ? 'Active' : 'Unavailable',
                  style: TextStyle(
                    fontSize: 10,
                    color: c.onlinePeers.contains(e.key)
                        ? YS.success
                        : yc.text2,
                  ),
                ),
              ],
            ),
            onTap: () {
              peerCtrl.text = e.key;
              setState(() {});
            },
          );
        }),
      ],
    );
  }

  Widget _conversation(
    BuildContext context,
    YColor yc, {
    VoidCallback? onContacts,
    VoidCallback? onSession,
  }) {
    final canChat = c.secure && _vizDone;
    final negotiating =
        !c.sessionEnded &&
        (c.awaitingApproval ||
            c.incomingRequest != null ||
            c.fetchingKey ||
            c.needsVerification ||
            c.approved);
    final showRetainedHistory =
        c.messages.isNotEmpty && (!c.secure || _vizDone) && !negotiating;
    return Column(
      children: [
        _chatHeader(context, yc, onContacts: onContacts, onSession: onSession),
        Divider(color: yc.border),
        if (c.identityChangePeer != null)
          _banner(
            context,
            YS.error,
            'Identity changed for ${c.identityChangePeer}',
            sub:
                'pinned ${c.identityChangeOldFingerprint} → presented ${c.identityChangeNewFingerprint}',
            action: Wrap(
              spacing: 4,
              children: [
                TextButton(
                  onPressed: c.rejectIdentityChange,
                  child: const Text('Reject'),
                ),
                FilledButton(
                  onPressed: c.trustReplacementKey,
                  child: const Text('Verify new key'),
                ),
              ],
            ),
          ),
        if (c.needsVerification && c.identityChangePeer == null)
          _banner(
            context,
            YS.warning,
            'Verify ${c.peerId} before connecting',
            sub: 'Fingerprint: ${c.peerFingerprint ?? ""}',
            action: FilledButton(
              onPressed: c.verifyPeer,
              child: const Text('I verified — trust key'),
            ),
          ),
        if (c.waitingForPeerOnline)
          _banner(
            context,
            YS.warning,
            'Waiting for ${c.peerId} to come online…',
            sub:
                '${c.peerId} is not connected to the relay right now. The request continues automatically when they connect.',
          ),
        if (c.awaitingApproval)
          _banner(
            context,
            YS.warning,
            'Waiting for ${c.peerId} to approve the connection…',
          ),
        if (c.secure && c.presenceLoaded && !c.peerOnline)
          _banner(
            context,
            YS.warning,
            '${c.peerId} is not connected to the relay',
            sub:
                'Messages cannot be delivered until they reconnect. End the session to discard the current keys.',
          ),
        if (c.sessionEnded && !c.secure && c.sessionEndNotice != null)
          _banner(
            context,
            yc.network,
            'Session ended',
            sub: c.sessionEndNotice,
            action: c.historyDecisionPending
                ? Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: c.keepHistoryAfterRemoteEnd,
                        child: const Text('Keep history'),
                      ),
                      TextButton(
                        onPressed: c.deleteHistoryAfterRemoteEnd,
                        child: const Text('Delete history'),
                      ),
                    ],
                  )
                : (c.messages.isNotEmpty
                      ? TextButton(
                          onPressed: c.deleteHistory,
                          child: const Text('Delete history'),
                        )
                      : null),
          ),
        Expanded(
          child: canChat || showRetainedHistory
              ? _messages(yc)
              : _handshake(yc),
        ),
        if (canChat && c.transferProgress.isNotEmpty) _transferProgress(yc),
        if (canChat) _composer(yc),
      ],
    );
  }

  Widget _transferProgress(YColor yc) {
    final entries = c.transferProgress.entries.toList();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: yc.elevated,
        border: Border(top: BorderSide(color: yc.border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final entry in entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c.transferLabels[entry.key] ?? 'Encrypted file transfer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: yc.text2),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${(entry.value.clamp(0.0, 1.0) * 100).round()}%',
                    style: TextStyle(fontSize: 11, color: yc.text2),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: LinearProgressIndicator(
                      value: entry.value.clamp(0.0, 1.0),
                      minHeight: 5,
                      backgroundColor: yc.border,
                      color: yc.primary,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _handshake(YColor yc) {
    if (!c.connected) {
      return _emptyState(
        yc,
        icon: Icons.hub_outlined,
        title: 'Connect to the relay to begin.',
        body:
            'Relay connectivity is separate from peer sessions. Incoming requests arrive automatically while you are connected.',
      );
    }
    if (c.sessionEnded &&
        !c.secure &&
        c.incomingRequest == null &&
        !c.awaitingApproval &&
        !c.needsVerification &&
        !c.fetchingKey &&
        c.identityChangePeer == null) {
      return _emptyState(
        yc,
        icon: Icons.lock_outline,
        title: 'No active secure session.',
        body:
            'The previous session ended and its keys were discarded. Request a new conversation — or wait for an incoming request. Each session needs fresh approval and new ephemeral keys.',
      );
    }
    return HandshakeFeed(
      key: ValueKey('feed-$_attemptStart'),
      c: c,
      start: _attemptStart,
      reduceMotion: widget.reduceMotion,
      onComplete: () {
        if (mounted) setState(() => _vizDone = true);
      },
    );
  }

  Widget _emptyState(
    YColor yc, {
    required IconData icon,
    required String title,
    required String body,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: yc.text2),
            const SizedBox(height: 12),
            Text(title, style: TextStyle(color: yc.text2)),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Text(
                body,
                textAlign: TextAlign.center,
                style: TextStyle(color: yc.text2, fontSize: 12, height: 1.4),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _messages(YColor yc) {
    if (c.messages.isEmpty) {
      return Center(
        child: Text(
          'Secure session active — type below.',
          style: TextStyle(color: yc.text2),
        ),
      );
    }
    final unread = c.unreadCounts[c.peerId] ?? 0;
    final firstUnread = c.firstUnreadMsgId[c.peerId];
    return Stack(
      children: [
        Positioned.fill(
          child: ListView.builder(
            controller: scroll,
            padding: const EdgeInsets.all(16),
            itemCount: c.messages.length,
            itemBuilder: (context, i) {
              final m = c.messages[i];
              final showDivider = firstUnread != null && m.msgId == firstUnread;
              if (!showDivider) return _bubble(m, yc);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(child: Divider(color: YS.warning)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            'New Messages',
                            style: TextStyle(fontSize: 10, color: YS.warning),
                          ),
                        ),
                        Expanded(child: Divider(color: YS.warning)),
                      ],
                    ),
                  ),
                  _bubble(m, yc),
                ],
              );
            },
          ),
        ),
        if (!_atBottom && unread > 0)
          Positioned(
            right: 16,
            bottom: 12,
            child: FilledButton.icon(
              onPressed: _scrollToNewest,
              icon: const Icon(Icons.arrow_downward, size: 15),
              label: Text(
                '$unread new ${unread == 1 ? "message" : "messages"}',
              ),
            ),
          ),
      ],
    );
  }

  Widget _chatHeader(
    BuildContext context,
    YColor yc, {
    VoidCallback? onContacts,
    VoidCallback? onSession,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: yc.elevated,
            child: Text(
              c.peerId.isEmpty ? '?' : c.peerId[0].toUpperCase(),
              style: TextStyle(color: yc.primary, fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.peerId.isEmpty ? 'No conversation' : c.peerId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: yc.text,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      Icons.circle,
                      size: 8,
                      color: c.secure ? YS.success : yc.text2,
                    ),
                    Text(
                      c.secure
                          ? 'Secure · AES-256-GCM'
                          : (c.connected
                                ? 'Connected to relay · no session'
                                : 'Offline'),
                      style: TextStyle(fontSize: 11, color: yc.text2),
                    ),
                    if (c.connected && c.peerId.isNotEmpty && c.presenceLoaded)
                      Text(
                        c.peerOnline ? '· Active' : '· Unavailable',
                        style: TextStyle(
                          fontSize: 11,
                          color: c.peerOnline ? YS.success : YS.warning,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (onContacts != null)
            IconButton(
              tooltip: 'Relay & contacts',
              onPressed: onContacts,
              icon: Icon(Icons.people_outline, size: 18, color: yc.text2),
            ),
          if (onSession != null)
            IconButton(
              tooltip: 'Session details',
              onPressed: onSession,
              icon: Icon(
                Icons.view_sidebar_outlined,
                size: 18,
                color: yc.text2,
              ),
            )
          else
            IconButton(
              tooltip: 'Toggle session panel',
              onPressed: () =>
                  setState(() => showSessionPanel = !showSessionPanel),
              icon: Icon(
                showSessionPanel
                    ? Icons.view_sidebar
                    : Icons.view_sidebar_outlined,
                size: 18,
                color: yc.text2,
              ),
            ),
          if (c.secure)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: OutlinedButton.icon(
                onPressed: _endSession,
                icon: const Icon(Icons.call_end, size: 15),
                label: const Text('End session'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: YS.error,
                  side: BorderSide(color: YS.error.withValues(alpha: 0.5)),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _banner(
    BuildContext context,
    Color color,
    String title, {
    String? sub,
    Widget? action,
  }) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        border: Border.all(color: color.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline, size: 16, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: color,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        style: TextStyle(
                          color: color.withValues(alpha: 0.8),
                          fontSize: 11,
                        ),
                      ),
                  ],
                ),
              ),
              if (action != null && action is! Wrap) action,
            ],
          ),
          if (action is Wrap)
            Padding(padding: const EdgeInsets.only(top: 6), child: action),
        ],
      ),
    );
  }

  Future<void> _attachFile() async {
    if (_pickingFile) return;
    setState(() => _pickingFile = true);
    try {
      final picked = await openFilePicker();
      if (picked == null || !mounted) return;
      final rawName = picked.name.trim().isEmpty ? picked.path : picked.name;
      final safe = sanitizeFileName(rawName);
      final ext = safe.contains('.') ? safe.split('.').last.toLowerCase() : '';
      if (!allowedFileExtensions.contains(ext)) {
        throw Exception('unsupported type (allowed: PDF, PNG, JPG, JPEG, TXT)');
      }
      final f = File(picked.path);
      final stat = await f.stat();
      if (stat.type != FileSystemEntityType.file) {
        throw Exception('not a file');
      }
      if (stat.size <= 0) throw Exception('file is empty');
      if (stat.size > maxFileBytes) {
        throw Exception('file exceeds the 5 MB limit');
      }
      final bytes = await f.readAsBytes();
      if (!mounted) return;
      final sha = crypto.sha256.convert(bytes).toString();
      final yc = context.yc;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Attach encrypted file'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'The file name and contents are encrypted end-to-end and sent in authenticated chunks (max 5 MB).',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Filename: $safe',
                    softWrap: true,
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: yc.text,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'File type: ${_fileTypeLabel(safe)}',
                    style: TextStyle(fontSize: 12, color: yc.text2),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Size: ${_fileSizeLabel(bytes.length)}',
                    style: TextStyle(fontSize: 12, color: yc.text2),
                  ),
                  const SizedBox(height: 8),
                  SelectableText(
                    'SHA-256: $sha',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 10,
                      color: yc.text2,
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Send encrypted'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      try {
        await c.sendFile(name: safe, bytes: bytes);
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text('Send failed: $e')));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Attach failed: $e')));
      }
    } finally {
      if (mounted) setState(() => _pickingFile = false);
    }
  }

  Widget _composer(YColor yc) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Attach encrypted file (PDF, PNG, JPG, TXT · max 5 MB)',
            onPressed: _attachFile,
            icon: Icon(Icons.attach_file, size: 19, color: yc.text2),
          ),
          Tooltip(
            message: 'Message persistence mode (Permanent by default)',
            child: OutlinedButton.icon(
              onPressed: () =>
                  setState(() => _disappearingMode = !_disappearingMode),
              icon: Icon(
                _disappearingMode ? Icons.timer : Icons.timer_off_outlined,
                size: 15,
                color: _disappearingMode ? YS.warning : yc.text2,
              ),
              label: Text(
                _disappearingMode ? 'Disappearing (10s)' : 'Permanent',
                style: TextStyle(
                  fontSize: 11,
                  color: _disappearingMode ? YS.warning : yc.text2,
                ),
              ),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                side: BorderSide(
                  color: _disappearingMode
                      ? YS.warning.withValues(alpha: 0.6)
                      : yc.border,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: inputCtrl,
              onSubmitted: (_) => _send(),
              decoration: const InputDecoration(
                hintText: 'Type an encrypted message…',
              ),
            ),
          ),
          const SizedBox(width: 10),
          IconButton.filled(
            onPressed: _send,
            icon: const Icon(Icons.send, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _bubble(ChatMessage m, YColor yc) {
    if (m.kind == MsgKind.system) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            m.text,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: yc.text2),
          ),
        ),
      );
    }
    if (m.kind == MsgKind.error) {
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: YS.error.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: YS.error.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            const Icon(Icons.gpp_bad, size: 16, color: YS.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                m.text,
                style: const TextStyle(color: YS.error, fontSize: 12),
              ),
            ),
          ],
        ),
      );
    }
    final mine = m.kind == MsgKind.mine;
    final expired = m.disappearing && m.expired;
    final concealed = m.disappearing && !m.expired && !m.revealed;
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 460),
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? yc.primary.withValues(alpha: 0.16) : yc.elevated,
        border: Border.all(
          color: mine ? yc.primary.withValues(alpha: 0.35) : yc.border,
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (expired)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.timer_off_outlined, size: 16, color: yc.text2),
                const SizedBox(width: 8),
                Text(
                  'Message expired',
                  style: TextStyle(
                    color: yc.text2,
                    fontSize: 12,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ],
            )
          else if (concealed)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.visibility_off_outlined,
                  size: 16,
                  color: YS.warning,
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Click to Reveal',
                      style: TextStyle(
                        color: yc.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      'Disappearing message · 10s after reveal',
                      style: TextStyle(fontSize: 9, color: yc.text2),
                    ),
                  ],
                ),
              ],
            )
          else if (m.isFile)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.description_outlined, size: 20, color: yc.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        m.fileName ?? 'file',
                        softWrap: true,
                        style: TextStyle(
                          color: yc.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 2,
                        children: [
                          _tag(_fileTypeLabel(m.fileName), yc.crypt),
                          Text(
                            _fileSizeLabel(m.fileSize ?? 0),
                            style: TextStyle(fontSize: 10, color: yc.text2),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      SelectableText(
                        'SHA-256: ${m.fileSha256 ?? '—'}',
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 9,
                          color: yc.text2,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else
            Text(m.text, style: TextStyle(color: yc.text, fontSize: 14)),
          if (m.disappearing && !expired)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.timer_outlined, size: 11, color: YS.warning),
                  const SizedBox(width: 4),
                  if (m.revealedAt == null)
                    Text(
                      'Disappearing · 10s after reveal',
                      style: TextStyle(fontSize: 9, color: YS.warning),
                    )
                  else
                    _DisappearingCountdown(
                      deadline: m.revealedAt!.add(c.disappearingTtl),
                    ),
                ],
              ),
            ),
          if (m.isFile &&
              m.kind == MsgKind.theirs &&
              m.fileBytes != null &&
              !m.fileSaved)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: OutlinedButton.icon(
                onPressed: () => _saveFile(m),
                icon: const Icon(Icons.save_alt, size: 14),
                label: const Text('Save As…'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          if (m.isFile && m.fileSaved)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Saved to chosen destination',
                style: TextStyle(fontSize: 10, color: YS.success),
              ),
            ),
          if (m.inspector != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shield_outlined, size: 11, color: yc.text2),
                  const SizedBox(width: 4),
                  Text(
                    'seq ${m.inspector!.seq} · tap to inspect',
                    style: TextStyle(fontSize: 10, color: yc.text2),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
    final t =
        '${m.time.hour.toString().padLeft(2, '0')}:${m.time.minute.toString().padLeft(2, '0')}';
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: concealed
            ? () => c.revealMessage(m.msgId)
            : (m.inspector == null ? null : () => _showInspector(m)),
        child: Column(
          crossAxisAlignment: mine
              ? CrossAxisAlignment.end
              : CrossAxisAlignment.start,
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
        Row(
          children: [
            Icon(Icons.shield_outlined, size: 16, color: yc.primary),
            const SizedBox(width: 8),
            Text(
              'Session',
              style: TextStyle(fontWeight: FontWeight.bold, color: yc.text),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _kv(
          'Status',
          c.secure ? 'secure' : (c.connected ? 'no session' : 'offline'),
          yc,
        ),
        _kv('Peer verified', c.peerVerified ? 'yes' : 'no', yc),
        _kv('Approved', c.approved ? 'yes' : 'no', yc),
        _kv('Key exchange', 'X25519', yc),
        _kv('KDF', 'HKDF-SHA256', yc),
        _kv('Encryption', 'AES-256-GCM', yc),
        _kv('Session id', c.sessionId ?? '—', yc),
        _kv(
          'Session age',
          c.sessionStartedAt == null
              ? '—'
              : '${DateTime.now().difference(c.sessionStartedAt!).inSeconds}s',
          yc,
        ),
        const Divider(height: 24),
        _kv('Encrypted', '${c.messagesEncrypted}', yc),
        _kv('Decrypted', '${c.messagesDecrypted}', yc),
        _kv('Replays rejected', '${c.replayRejected}', yc),
        _kv('Auth failures', '${c.authFailures}', yc),
        if (c.handshakeVerifiedFingerprint != null) ...[
          const Divider(height: 24),
          Text(
            'Handshake peer fingerprint (TOFU)',
            style: TextStyle(fontSize: 11, color: yc.text2),
          ),
          const SizedBox(height: 4),
          _mono(c.handshakeVerifiedFingerprint!, size: 11),
        ],
        const SizedBox(height: 16),
        if (c.secure)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: OutlinedButton.icon(
              onPressed: c.rekeyInProgress
                  ? null
                  : () async {
                      try {
                        await c.requestRekey();
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(
                            context,
                          ).showSnackBar(SnackBar(content: Text('$e')));
                        }
                      }
                    },
              icon: const Icon(Icons.autorenew, size: 16),
              label: Text(
                c.rekeyInProgress ? 'Rekey in progress…' : 'Renew Session Keys',
              ),
            ),
          ),
        if (c.secure)
          OutlinedButton.icon(
            onPressed: _endSession,
            icon: const Icon(Icons.call_end, size: 16),
            label: const Text('End session'),
          ),
      ],
    );
  }

  Widget _kv(String k, String v, YColor yc) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(k, style: TextStyle(fontSize: 12, color: yc.text2)),
        Flexible(
          child: Text(
            v,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 11,
              color: yc.text,
              fontFamily: 'monospace',
            ),
          ),
        ),
      ],
    ),
  );
}

class _DisappearingCountdown extends StatefulWidget {
  const _DisappearingCountdown({required this.deadline});
  final DateTime deadline;
  @override
  State<_DisappearingCountdown> createState() => _DisappearingCountdownState();
}

class _DisappearingCountdownState extends State<_DisappearingCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final remaining = widget.deadline
        .difference(DateTime.now())
        .inSeconds
        .clamp(0, 10);
    return Text(
      'Expires in ${remaining}s',
      style: const TextStyle(fontSize: 9, color: YS.warning),
    );
  }
}

// ---------------------------------------------------------------------------
// Progressive handshake feed
// ---------------------------------------------------------------------------
class _FeedEntry {
  final String label;
  final CryptoEvent event;
  final bool failure;
  _FeedEntry(this.label, this.event, {this.failure = false});
}

const Map<String, String> _feedLabels = {
  'RELAY_CONNECTED': 'Connected to relay',
  'RELAY_LOGGED_IN': 'Ed25519 identity authenticated with relay',
  'PEER_KEY_FETCHED': 'Peer public key retrieved',
  'PEER_IDENTITY_VERIFIED': 'Peer fingerprint verified',
  'CONNECTION_REQUEST_SENT': 'Signed connection request transmitted',
  'CONNECTION_REQUEST_RECEIVED': 'Authenticated connection request received',
  'CONNECTION_APPROVED': 'Connection approved',
  'EPHEMERAL_KEY_GENERATED': 'Ephemeral X25519 key pair generated',
  'HANDSHAKE_SIGNED': 'Signed handshake transmitted',
  'HANDSHAKE_SENT': 'Signed handshake transmitted',
  'HANDSHAKE_RECEIVED': 'Signed handshake received',
  'SIGNATURE_VERIFIED': 'Peer signature verified',
  'SHARED_SECRET_COMPUTED': 'Shared secret computed locally',
  'SESSION_KEYS_DERIVED': 'HKDF session keys derived',
  'KEY_CONFIRMATION_SENT': 'Key confirmation sent',
  'KEY_CONFIRMATION_VERIFIED': 'Key confirmation verified',
  'SESSION_ESTABLISHED': 'SECURE SESSION ESTABLISHED',
};

const Set<String> _feedFailures = {
  'SIGNATURE_REJECTED',
  'AUTHENTICATION_FAILED',
  'HANDSHAKE_REJECTED',
  'CONNECTION_REJECTED',
  'APPROVAL_REJECTED',
  'CONNECTION_EXPIRED',
  'IDENTITY_KEY_CHANGED',
  'IDENTITY_CHANGE_ACCEPTED',
};

class HandshakeFeed extends StatefulWidget {
  const HandshakeFeed({
    super.key,
    required this.c,
    required this.start,
    required this.reduceMotion,
    required this.onComplete,
  });
  final RelayController c;
  final int start;
  final bool reduceMotion;
  final VoidCallback onComplete;

  @override
  State<HandshakeFeed> createState() => _HandshakeFeedState();
}

class _HandshakeFeedState extends State<HandshakeFeed> {
  static const _speeds = <String, int>{
    'Slow': 3000,
    'Normal': 2000,
    'Fast': 700,
  };
  String _speed = 'Normal';
  Timer? _timer;
  int _revealed = 0;
  bool _completed = false;

  RelayController get c => widget.c;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    if (widget.reduceMotion) {
      _revealed = _entries().length;
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeComplete());
    } else {
      _seed();
      _startTimer();
    }
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    _timer?.cancel();
    super.dispose();
  }

  void _onChange() {
    if (widget.reduceMotion) {
      _revealed = _entries().length;
      WidgetsBinding.instance.addPostFrameCallback((_) => _maybeComplete());
    } else {
      _seed();
      _startTimer();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeComplete());
  }

  /// Show the first recorded event immediately, then reveal the rest one by one.
  void _seed() {
    final total = _entries().length;
    if (_revealed == 0 && total > 0) setState(() => _revealed = 1);
  }

  void _startTimer() {
    if (_timer != null || _completed) return;
    _timer = Timer.periodic(
      Duration(milliseconds: _speeds[_speed]!),
      (_) => _tick(),
    );
  }

  void _tick() {
    if (!mounted) return;
    final total = _entries().length;
    if (_revealed < total) {
      setState(() => _revealed++);
    }
    _maybeComplete();
  }

  void _maybeComplete() {
    if (!mounted || _completed) return;
    final entries = _entries();
    if (!c.secure) return;
    if (_revealed >= entries.length) {
      _completed = true;
      _timer?.cancel();
      _timer = null;
      widget.onComplete();
    }
  }

  void _skip() {
    _revealed = _entries().length;
    _timer?.cancel();
    _timer = null;
    setState(() {});
    _maybeComplete();
  }

  List<_FeedEntry> _entries() {
    final out = <_FeedEntry>[];
    for (var i = widget.start; i < c.events.length; i++) {
      final e = c.events[i];
      final label = _feedLabels[e.type];
      if (label != null) {
        out.add(_FeedEntry(label, e));
      } else if (_feedFailures.contains(e.type)) {
        out.add(_FeedEntry(e.summary, e, failure: true));
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final entries = _entries();
    final shown = entries.take(_revealed).toList();
    final done = _completed;
    final failed = shown.any((e) => e.failure);
    return Column(
      children: [
        Expanded(
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: BoxDecoration(
              color: yc.elevated,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: yc.border),
            ),
            child: ListView(
              children: [
                Row(
                  children: [
                    Icon(Icons.terminal, size: 15, color: yc.crypt),
                    const SizedBox(width: 8),
                    Text(
                      'connection.log',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: yc.text2,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${shown.length}/${entries.length}',
                      style: TextStyle(fontSize: 10, color: yc.text2),
                    ),
                  ],
                ),
                Divider(color: yc.border, height: 18),
                for (final e in shown) _line(yc, e),
                if (_waiting)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '[·] ${c.waitingForPeerOnline ? "Waiting for ${c.peerId} to connect to the relay…" : (c.fetchingKey ? "Retrieving public key…" : "Waiting for ${c.peerId}'s approval…")}',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: YS.warning,
                      ),
                    ),
                  ),
                if (shown.isEmpty)
                  Text(
                    '[·] Starting…',
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: yc.text2,
                    ),
                  ),
                if (done)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      'SECURE SESSION ESTABLISHED',
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: YS.success,
                      ),
                    ),
                  ),
                if (failed)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      'The secure session was not established. The step above failed.',
                      style: TextStyle(
                        fontSize: 12,
                        color: YS.error,
                        height: 1.4,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Actual recorded protocol events, revealed progressively. '
                  'Keys are masked; only public values are shown.',
                  style: TextStyle(fontSize: 10, color: yc.text2),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              SegmentedButton<String>(
                style: const ButtonStyle(
                  visualDensity: VisualDensity.compact,
                  textStyle: WidgetStatePropertyAll(TextStyle(fontSize: 10)),
                ),
                segments: [
                  for (final s in _speeds.keys)
                    ButtonSegment(value: s, label: Text(s)),
                ],
                selected: {_speed},
                onSelectionChanged: (s) {
                  setState(() => _speed = s.first);
                  _timer?.cancel();
                  _timer = null;
                  _startTimer();
                },
              ),
              const SizedBox(width: 6),
              TextButton(onPressed: _skip, child: const Text('Skip')),
            ],
          ),
        ),
      ],
    );
  }

  bool get _waiting =>
      !_completed &&
      _revealed >= _entries().length &&
      (c.waitingForPeerOnline || c.awaitingApproval || c.fetchingKey);

  Widget _line(YColor yc, _FeedEntry e) {
    final color = e.failure
        ? YS.error
        : e.event.type == 'SESSION_ESTABLISHED'
        ? YS.success
        : yc.text;
    final rows = <Widget>[
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            e.failure ? '[✗] ' : '[✓] ',
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 12,
              color: e.failure ? YS.error : YS.success,
            ),
          ),
          Expanded(
            child: Text(
              e.label,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: color,
                fontWeight: e.event.type == 'SESSION_ESTABLISHED'
                    ? FontWeight.w700
                    : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    ];
    for (final kv in e.event.data.entries) {
      rows.add(
        Padding(
          padding: const EdgeInsets.only(left: 28, top: 1),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 78,
                child: Text(
                  kv.key,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 9,
                    color: yc.text2,
                  ),
                ),
              ),
              Expanded(
                child: _monoScroll('${kv.value}', size: 9, color: yc.text2),
              ),
            ],
          ),
        ),
      );
    }
    if (e.event.type == 'SHARED_SECRET_COMPUTED') {
      rows.add(_maskedRow(yc, 'shared secret'));
    }
    if (e.event.type == 'SESSION_KEYS_DERIVED') {
      rows.add(_maskedRow(yc, 'key A→B'));
      rows.add(_maskedRow(yc, 'key B→A'));
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _maskedRow(YColor yc, String label) => Padding(
    padding: const EdgeInsets.only(left: 28, top: 1),
    child: Row(
      children: [
        SizedBox(
          width: 78,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 9,
              color: yc.text2,
            ),
          ),
        ),
        Text(
          '*****  (never transmitted)',
          style: TextStyle(fontSize: 9, color: YS.warning),
        ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Inline message inspector
// ---------------------------------------------------------------------------
class MessageInspectorDialog extends StatefulWidget {
  const MessageInspectorDialog({super.key, required this.message});
  final ChatMessage message;
  @override
  State<MessageInspectorDialog> createState() => _MessageInspectorDialogState();
}

class _MessageInspectorDialogState extends State<MessageInspectorDialog> {
  bool _hex = false;
  int _perspective = 0;

  String _bytes(List<int> b) => _hex ? hex(b) : base64.encode(b);

  String _preview(List<int> b) {
    final h = hex(b);
    return h.length > 16 ? '${h.substring(0, 16)}…' : h;
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    final m = widget.message;
    final ins = m.inspector!;
    final ctBytes = unb64(ins.ciphertextB64);
    final cipherOnly = ctBytes.length > 16
        ? ctBytes.sublist(0, ctBytes.length - 16)
        : ctBytes;
    final stages = <(String, String, Color)>[
      ('Plaintext at this endpoint', m.text, yc.text),
      ('UTF-8 encoding', '${utf8.encode(m.text).length} bytes', yc.text2),
      ('Sequence number', '${ins.seq}', yc.text2),
      ('Nonce (12 bytes)', _bytes(ins.nonce), yc.crypt),
      ('Associated data (AAD)', _bytes(ins.aad), yc.crypt),
      (
        'AES-256-GCM encryption',
        '${ins.keyLabel} · ${cipherOnly.length} bytes',
        yc.primary,
      ),
      ('Ciphertext', _bytes(cipherOnly), yc.text2),
      ('Authentication tag (16 B)', _bytes(ins.tag), yc.crypt),
      (
        'Network transmission',
        '${ctBytes.length + ins.nonce.length} bytes on wire',
        yc.network,
      ),
      (
        'Authentication + replay check',
        ins.direction == 'received'
            ? 'GCM tag verified · seq ${ins.seq} accepted'
            : 'GCM tag produced · seq ${ins.seq} bound in AAD',
        YS.success,
      ),
      (
        'Decryption result',
        ins.direction == 'received'
            ? 'authenticated plaintext recovered'
            : 'decrypts on the peer with the matching key',
        yc.text,
      ),
    ];
    final ctPreview = ins.ciphertextB64.length > 64
        ? '${ins.ciphertextB64.substring(0, 64)}…'
        : ins.ciphertextB64;
    final perspectiveRows = switch (_perspective) {
      1 => [
        ('Routing from → to', 'sender → receiver'),
        ('Message type', 'msg'),
        ('Sequence', '${ins.seq}'),
        ('Nonce', _preview(ins.nonce)),
        ('Ciphertext (base64)', ctPreview),
        ('Payload size', '${unb64(ins.ciphertextB64).length} bytes'),
        ('Plaintext', 'NOT AVAILABLE to relay'),
      ],
      _ => [
        ('Plaintext', m.text),
        ('Encryption', 'AES-256-GCM (${ins.keyLabel})'),
        ('Ciphertext (base64)', ctPreview),
        ('Auth tag', _preview(ins.tag)),
        ('Verification', _perspective == 0 ? 'tag produced' : 'tag verified ✓'),
        ('Replay check', 'seq ${ins.seq} accepted'),
      ],
    };
    final perspectiveLabel = _perspective == 1
        ? 'The relay sees only ciphertext and public routing metadata.'
        : _perspective == 0
        ? 'The sender holds the plaintext and the send key — private.'
        : 'The receiver decrypts with the matching key — private.';
    return Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.manage_search, size: 18, color: yc.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Message inspection',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: yc.text,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
            ),
            Divider(color: yc.border),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Encryption lifecycle',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: yc.text,
                          ),
                        ),
                      ),
                      SegmentedButton<bool>(
                        style: const ButtonStyle(
                          visualDensity: VisualDensity.compact,
                          textStyle: WidgetStatePropertyAll(
                            TextStyle(fontSize: 10),
                          ),
                        ),
                        segments: const [
                          ButtonSegment(value: false, label: Text('Base64')),
                          ButtonSegment(value: true, label: Text('Hex')),
                        ],
                        selected: {_hex},
                        onSelectionChanged: (s) =>
                            setState(() => _hex = s.first),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Encoding (Base64/Hex) is not encryption — it only represents bytes as text.',
                    style: TextStyle(fontSize: 11, color: yc.text2),
                  ),
                  const SizedBox(height: 14),
                  ...stages.map((s) => _pipelineRow(yc, s.$1, s.$2, s.$3)),
                  const SizedBox(height: 16),
                  Text(
                    'Perspectives',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: yc.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<int>(
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      textStyle: WidgetStatePropertyAll(
                        TextStyle(fontSize: 10),
                      ),
                    ),
                    segments: const [
                      ButtonSegment(value: 0, label: Text('Sender')),
                      ButtonSegment(value: 1, label: Text('Relay')),
                      ButtonSegment(value: 2, label: Text('Receiver')),
                    ],
                    selected: {_perspective},
                    onSelectionChanged: (s) =>
                        setState(() => _perspective = s.first),
                  ),
                  const SizedBox(height: 10),
                  _panel(
                    context,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          perspectiveLabel,
                          style: TextStyle(fontSize: 11, color: yc.text2),
                        ),
                        const SizedBox(height: 8),
                        ...perspectiveRows.map(
                          (r) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 140,
                                  child: Text(
                                    r.$1,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: yc.text2,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: _monoScroll(
                                    r.$2,
                                    size: 11,
                                    color: yc.text,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Session keys and private keys are never displayed. The relay can see addresses, ports, sizes, timing and public handshake data — never message text.',
                    style: TextStyle(
                      fontSize: 11,
                      color: yc.text2,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.tonal(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 6,
            height: 6,
            margin: const EdgeInsets.only(top: 6),
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 180,
            child: Text(label, style: TextStyle(fontSize: 12, color: yc.text2)),
          ),
          Expanded(child: _monoScroll(value, size: 11, color: yc.text)),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Security Center — real application security telemetry & identity settings
// ---------------------------------------------------------------------------
class SecurityCenterView extends StatefulWidget {
  const SecurityCenterView({
    super.key,
    required this.c,
    required this.reduceMotion,
    required this.onReduceMotion,
  });
  final RelayController c;
  final bool reduceMotion;
  final ValueChanged<bool> onReduceMotion;
  @override
  State<SecurityCenterView> createState() => _SecurityCenterViewState();
}

class _SecurityCenterViewState extends State<SecurityCenterView> {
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
  void dispose() {
    peer.dispose();
    key.dispose();
    relay.dispose();
    super.dispose();
  }

  String _connectionLabel() {
    if (c.secure) return 'Encrypted session with ${c.peerId}';
    if (c.loggedIn) return 'Logged in as ${c.myId} (${c.serverAddr})';
    if (c.connected) return 'Connected to ${c.serverAddr}';
    return 'Offline';
  }

  (String, Color) _verificationStatus() {
    if (c.identityChangePeer != null) {
      return ('Key changed for ${c.identityChangePeer} (blocked)', YS.error);
    }
    if (c.peerId.isEmpty) return ('No peer selected', YS.warning);
    if (c.peerVerified) return ('Verified (fingerprint pinned)', YS.success);
    if (c.contacts.containsKey(c.peerId)) {
      return ('Unverified (first-contact TOFU)', YS.warning);
    }
    return ('Unknown peer', YS.warning);
  }

  String _sessionAge() {
    final started = c.sessionStartedAt;
    if (started == null || !c.secure) return '—';
    final d = DateTime.now().difference(started);
    if (d.inMinutes >= 1) return '${d.inMinutes}m ${d.inSeconds % 60}s';
    return '${d.inSeconds}s';
  }

  String? _timelineTitle(CryptoEvent ev) {
    switch (ev.type) {
      case 'SESSION_ESTABLISHED':
        return 'Encrypted session established';
      case 'PEER_IDENTITY_VERIFIED':
        return 'Peer identity independently verified';
      case 'CONNECTION_REJECTED':
      case 'APPROVAL_REJECTED':
      case 'HANDSHAKE_REJECTED':
        return 'Connection rejected';
      case 'IDENTITY_KEY_CHANGED':
        return 'Identity key changed — verification required';
      case 'IDENTITY_CHANGE_ACCEPTED':
        return 'Identity key change accepted';
      case 'IDENTITY_CHANGE_REJECTED':
        return 'Changed identity key rejected';
      case 'SIGNATURE_REJECTED':
        return 'Invalid signature detected';
      case 'AUTHENTICATION_FAILED':
        return ev.phase == 'Messaging'
            ? 'Message tampering detected'
            : 'Invalid signature detected';
      case 'REPLAY_REJECTED':
        return 'Replay attack blocked';
      case 'SESSION_TERMINATED':
        return 'Session terminated';
      case 'SESSION_REKEYED':
        return 'Session successfully rekeyed';
      case 'FILE_TRANSFER_REJECTED':
        return 'Suspicious file transfer rejected';
      default:
        return null;
    }
  }

  Color _timelineColor(CryptoEvent ev) {
    switch (ev.type) {
      case 'SESSION_ESTABLISHED':
      case 'PEER_IDENTITY_VERIFIED':
      case 'SESSION_REKEYED':
        return YS.success;
      case 'IDENTITY_CHANGE_ACCEPTED':
        return YS.warning;
      case 'SESSION_TERMINATED':
        return ev.ok == false ? YS.error : YS.warning;
      default:
        return YS.error;
    }
  }

  @override
  Widget build(BuildContext context) {
    final yc = context.yc;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final (verifyLabel, verifyColor) = _verificationStatus();
        final timeline = c.events.reversed
            .where((ev) => _timelineTitle(ev) != null)
            .toList();
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Row(
              children: [
                Icon(Icons.shield, size: 18, color: yc.primary),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Security Center',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: yc.text,
                    ),
                  ),
                ),
                const Spacer(),
                _tag(
                  c.secure ? 'E2EE active' : 'live state',
                  c.secure ? YS.success : yc.crypt,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Real-time cryptographic posture and protocol events from the active session. '
              'Private keys, raw session keys and shared secrets are never displayed.',
              style: TextStyle(fontSize: 12, color: yc.text2, height: 1.4),
            ),
            const SizedBox(height: 16),
            if (c.identityChangePeer != null) ...[
              _panel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.warning_amber,
                          size: 18,
                          color: YS.error,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Key-change warning: ${c.identityChangePeer}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: YS.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Pinned: ${c.identityChangeOldFingerprint ?? "—"} · '
                      'Presented: ${c.identityChangeNewFingerprint ?? "—"}',
                      style: TextStyle(
                        fontSize: 11,
                        color: yc.text2,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: c.rejectIdentityChange,
                          child: const Text('Reject new key'),
                        ),
                        FilledButton(
                          onPressed: c.trustReplacementKey,
                          child: const Text('I verified the new fingerprint'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
            ],
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Session & Cryptographic Posture',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: yc.text,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _infoRow('Connection status', _connectionLabel(), yc),
                  _infoRow(
                    'Peer identity verification',
                    verifyLabel,
                    yc,
                    valueColor: verifyColor,
                  ),
                  _infoRow(
                    'Cryptographic algorithms',
                    'Ed25519 · X25519 · HKDF-SHA256 · AES-256-GCM',
                    yc,
                  ),
                  _infoRow('Session age', _sessionAge(), yc),
                  _infoRow(
                    'Session identifier',
                    c.sessionId ?? '—',
                    yc,
                    mono: true,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Security Counters',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: yc.text,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _statTile(
                        'Encrypted sent',
                        '${c.messagesEncrypted}',
                        yc.primary,
                        yc,
                      ),
                      _statTile(
                        'Encrypted received',
                        '${c.messagesDecrypted}',
                        YS.success,
                        yc,
                      ),
                      _statTile(
                        'Authentication failures',
                        '${c.authFailures}',
                        c.authFailures > 0 ? YS.error : yc.text2,
                        yc,
                      ),
                      _statTile(
                        'Replay rejections',
                        '${c.replayRejected}',
                        c.replayRejected > 0 ? YS.warning : yc.text2,
                        yc,
                      ),
                      _statTile(
                        'Key-change warnings',
                        '${c.keyChangeWarnings}',
                        c.keyChangeWarnings > 0 ? YS.error : yc.text2,
                        yc,
                      ),
                      _statTile(
                        'Session renewals',
                        '${c.sessionRenewals}',
                        yc.crypt,
                        yc,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.timeline, size: 16, color: yc.primary),
                      const SizedBox(width: 8),
                      Text(
                        'Security Event Timeline',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: yc.text,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${timeline.length} events',
                        style: TextStyle(fontSize: 11, color: yc.text2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (timeline.isEmpty)
                    Text(
                      'No security events recorded yet.',
                      style: TextStyle(fontSize: 12, color: yc.text2),
                    )
                  else
                    for (final ev in timeline.take(40)) _eventRow(ev, yc),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const BrandMark(size: 26),
                      const SizedBox(width: 8),
                      Text(
                        'Identity & Keys',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: yc.text,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _tag(c.myId.isEmpty ? 'none' : c.myId, yc.crypt),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _monoScroll(
                          c.identity?.fingerprint ?? '',
                          size: 11,
                          color: yc.text2,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Public key',
                              style: TextStyle(fontSize: 11, color: yc.text2),
                            ),
                            _monoScroll(
                              b64(c.identity?.publicKey ?? const []),
                              size: 10,
                              color: yc.text,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      if (c.identity != null)
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: QrImageView(
                            data: b64(c.identity!.publicKey),
                            size: 84,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () {
                          Clipboard.setData(
                            ClipboardData(
                              text: b64(c.identity?.publicKey ?? const []),
                            ),
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Public key copied')),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 14),
                        label: const Text('Copy public key'),
                      ),
                      OutlinedButton.icon(
                        onPressed: c.signOut,
                        icon: const Icon(Icons.switch_account, size: 14),
                        label: const Text('Switch identity'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Trusted Contacts',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: yc.text,
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (c.contacts.isEmpty)
                    Text(
                      'None yet.',
                      style: TextStyle(fontSize: 12, color: yc.text2),
                    ),
                  ...c.contacts.entries.map(
                    (e) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        c.verifiedPeers.contains(e.key)
                            ? Icons.verified_user
                            : Icons.person_outline,
                        size: 16,
                        color: c.verifiedPeers.contains(e.key)
                            ? YS.success
                            : yc.text2,
                      ),
                      title: Text(
                        e.key,
                        style: TextStyle(color: yc.text, fontSize: 13),
                      ),
                      subtitle: _mono(
                        fingerprintOf(e.value),
                        size: 9,
                        color: yc.text2,
                      ),
                    ),
                  ),
                  const Divider(height: 20),
                  Text(
                    'Adding a key manually is first-contact trust. Verify fingerprints out of band.',
                    style: TextStyle(fontSize: 11, color: yc.text2),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 160,
                        child: TextField(
                          controller: peer,
                          decoration: const InputDecoration(
                            labelText: 'Peer ID',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 320,
                        child: TextField(
                          controller: key,
                          decoration: const InputDecoration(
                            labelText: 'Peer public key (base64)',
                          ),
                        ),
                      ),
                      FilledButton(
                        onPressed: () async {
                          try {
                            await c.addContact(peer.text, key.text);
                            peer.clear();
                            key.clear();
                            setState(() {});
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(
                                context,
                              ).showSnackBar(SnackBar(content: Text('$e')));
                            }
                          }
                        },
                        child: const Text('Add'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            _panel(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Preferences & Relay',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: yc.text,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Reduce motion skips the progressive handshake animation.',
                              style: TextStyle(fontSize: 11, color: yc.text2),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Reduce motion',
                            style: TextStyle(color: yc.text2, fontSize: 12),
                          ),
                          const SizedBox(width: 4),
                          Switch(
                            value: widget.reduceMotion,
                            onChanged: widget.onReduceMotion,
                          ),
                        ],
                      ),
                    ],
                  ),
                  const Divider(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: relay,
                          decoration: const InputDecoration(
                            labelText: 'Relay host:port',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () {
                          c.serverAddr = relay.text;
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Relay address saved'),
                            ),
                          );
                        },
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _infoRow(
    String label,
    String value,
    YColor yc, {
    Color? valueColor,
    bool mono = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 190,
          child: Text(label, style: TextStyle(fontSize: 12, color: yc.text2)),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              color: valueColor ?? yc.text,
              fontFamily: mono ? 'monospace' : null,
            ),
          ),
        ),
      ],
    ),
  );

  Widget _statTile(String label, String value, Color accent, YColor yc) =>
      Container(
        width: 175,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: yc.elevated,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: yc.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 11, color: yc.text2)),
          ],
        ),
      );

  Widget _eventRow(CryptoEvent ev, YColor yc) {
    final t =
        '${ev.time.hour.toString().padLeft(2, '0')}:${ev.time.minute.toString().padLeft(2, '0')}:${ev.time.second.toString().padLeft(2, '0')}';
    final col = _timelineColor(ev);
    final title = _timelineTitle(ev) ?? 'Security event';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t,
            style: TextStyle(
              fontSize: 10,
              color: yc.text2,
              fontFamily: 'monospace',
            ),
          ),
          const SizedBox(width: 8),
          _tag(ev.phase, col),
          const SizedBox(width: 8),
          Expanded(
            child: Text(title, style: TextStyle(fontSize: 12, color: col)),
          ),
        ],
      ),
    );
  }
}
