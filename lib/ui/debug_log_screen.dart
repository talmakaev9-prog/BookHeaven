import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/debug_log.dart';

void openDebugLog(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DebugLogScreen()));

/// Settings → Debug log: every error and warning the app recorded, with Copy.
class DebugLogScreen extends StatefulWidget {
  const DebugLogScreen({super.key});

  @override
  State<DebugLogScreen> createState() => _DebugLogScreenState();
}

class _DebugLogScreenState extends State<DebugLogScreen> {
  bool _errorsOnly = false;
  bool _showPrevious = false;

  Future<void> _copy({required bool includePrevious}) async {
    await DebugLog.copyToClipboard(includePrevious: includePrevious);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Debug log copied. Paste it into a message or bug report.')),
    );
  }

  bool _isProblem(String l) =>
      l.contains('ERROR') || l.contains('[freeze]') || l.contains('[frame]') || l.contains('[reader] ') && l.contains('rror');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Debug log'),
        actions: [
          IconButton(
            tooltip: 'Copy everything',
            icon: const Icon(Icons.copy_all),
            onPressed: () => _copy(includePrevious: true),
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'session':
                  _copy(includePrevious: false);
                case 'clear':
                  DebugLog.clear();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'session', child: Text('Copy this session only')),
              PopupMenuItem(value: 'clear', child: Text('Clear this session')),
            ],
          ),
        ],
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: DebugLog.changes,
        builder: (context, _, _) {
          final source = _showPrevious ? DebugLog.previousSession.split('\n') : DebugLog.lines;
          final lines = (_errorsOnly ? source.where(_isProblem) : source).toList().reversed.toList();
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                'Errors, freezes and reader messages are recorded here, also across restarts. '
                'Tap Copy (top right) and paste the text to whoever is fixing the problem.',
                style: t.textTheme.bodySmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Wrap(spacing: 8, children: [
                FilterChip(
                  label: Text('Errors only (${DebugLog.errorCount.value})'),
                  selected: _errorsOnly,
                  onSelected: (v) => setState(() => _errorsOnly = v),
                ),
                FilterChip(
                  label: const Text('Previous session'),
                  selected: _showPrevious,
                  onSelected: (v) => setState(() => _showPrevious = v),
                ),
              ]),
            ),
            if (AppServices.ready)
              SwitchListTile(
                dense: true,
                title: const Text('Show the debug button on every screen'),
                value: AppServices.I.settings.get<bool>('debugButton'),
                onChanged: (v) => setState(() => AppServices.I.settings.set('debugButton', v)),
              ),
            const Divider(height: 1),
            Expanded(
              child: lines.isEmpty
                  ? const Center(child: Text('Nothing recorded.'))
                  : ListView.builder(
                      padding: const EdgeInsets.all(8),
                      itemCount: lines.length,
                      itemBuilder: (c, i) {
                        final l = lines[i];
                        final bad = _isProblem(l);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: SelectableText(
                            l,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11.5,
                              color: bad ? t.colorScheme.error : null,
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

/// Small draggable bug button drawn above every screen (readers included),
/// so the log can be reached even when a screen is blank. A red dot shows
/// how many errors were recorded.
class DebugButtonOverlay extends StatefulWidget {
  const DebugButtonOverlay({super.key, required this.child, required this.navigatorKey});
  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<DebugButtonOverlay> createState() => _DebugButtonOverlayState();
}

class _DebugButtonOverlayState extends State<DebugButtonOverlay> {
  Offset? _pos;

  @override
  Widget build(BuildContext context) {
    final enabled = AppServices.ready && AppServices.I.settings.get<bool>('debugButton');
    if (!enabled) return widget.child;
    final size = MediaQuery.sizeOf(context);
    final pos = _pos ?? Offset(size.width - 52, size.height * 0.62);
    return Stack(children: [
      widget.child,
      Positioned(
        left: pos.dx.clamp(0.0, size.width - 44),
        top: pos.dy.clamp(24.0, size.height - 44),
        child: GestureDetector(
          onPanUpdate: (d) => setState(() => _pos = (_pos ?? pos) + d.delta),
          child: ValueListenableBuilder<int>(
            valueListenable: DebugLog.errorCount,
            builder: (context, errors, _) => Material(
              color: Colors.black.withValues(alpha: 0.55),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  final nav = widget.navigatorKey.currentState;
                  if (nav == null) return;
                  nav.push(MaterialPageRoute(builder: (_) => const DebugLogScreen()));
                },
                onLongPress: () async {
                  await DebugLog.copyToClipboard();
                  final ctx = widget.navigatorKey.currentContext;
                  if (ctx != null && ctx.mounted) {
                    ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(const SnackBar(content: Text('Debug log copied')));
                  }
                },
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Stack(alignment: Alignment.center, children: [
                    const Icon(Icons.bug_report_outlined, color: Colors.white, size: 22),
                    if (errors > 0)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: const BoxDecoration(color: Colors.redAccent, shape: BoxShape.circle),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}
