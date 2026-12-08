import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../core/native.dart';
import 'reader_themes.dart';

export 'reader_themes.dart';

const readerFonts = <String, String>{
  'publisher': 'Book default',
  'serif': 'Serif (Literata / Noto Serif)',
  'sans': 'Sans (Inter / Noto Sans)',
  'atkinson': 'Atkinson Hyperlegible',
  'serif-jp': 'Noto Serif JP',
  'sans-jp': 'Noto Sans JP',
  'serif-sc': 'Noto Serif SC',
  'sans-sc': 'Noto Sans SC',
};

/// The style object handed to reader.js.
Map<String, dynamic> readerStyleJson(AppServices app) {
  final s = app.settings;
  final fonts = (s.get<List>('userFonts')).cast<String>();
  return {
    'theme': s.get<String>('readerTheme'),
    'font': s.get<String>('readerFont'),
    'fontSize': s.get<int>('readerFontSize'),
    'lineHeight': s.get<double>('readerLineHeight'),
    'margin': s.get<int>('readerMargin'),
    'flow': s.get<String>('readerFlow'),
    'justify': s.get<bool>('readerJustify'),
    'hyphenate': s.get<bool>('readerHyphenate'),
    'verticalJa': s.get<bool>('readerVerticalJa'),
    'columns': 2,
    'animated': !WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.disableAnimations,
    'userFonts': [
      for (final f in fonts) {'family': p.basenameWithoutExtension(f), 'url': '${app.server.origin}/fonts/${Uri.encodeComponent(f)}'},
    ],
  };
}

/// Quick theme and font sheet.
class ReaderSettingsSheet extends StatefulWidget {
  const ReaderSettingsSheet({super.key, required this.onChanged, this.pdf = false});
  final VoidCallback onChanged;
  final bool pdf;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet> {
  AppServices get app => AppServices.I;
  double _brightness = -1;

  void _set(String k, Object v) {
    app.settings.set(k, v);
    setState(() {});
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final s = app.settings;
    final fonts = {...readerFonts};
    for (final f in (s.get<List>('userFonts')).cast<String>()) {
      fonts[p.basenameWithoutExtension(f)] = p.basenameWithoutExtension(f);
    }
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Theme', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final t in readerThemes)
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Semantics(
                        label: '${t.label} theme',
                        selected: s.get<String>('readerTheme') == t.id,
                        button: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(24),
                          onTap: () => _set('readerTheme', t.id),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: t.bg,
                              shape: BoxShape.circle,
                              border: Border.all(
                                width: s.get<String>('readerTheme') == t.id ? 3 : 1,
                                color: s.get<String>('readerTheme') == t.id
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.grey,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text('Aa', style: TextStyle(color: t.fg, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(children: [
                const Icon(Icons.brightness_6_outlined),
                Expanded(
                  child: Slider(
                    value: _brightness < 0 ? 0.5 : _brightness,
                    onChanged: (v) {
                      setState(() => _brightness = v);
                      Native.setBrightness(v);
                    },
                  ),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => _brightness = -1);
                    Native.setBrightness(-1);
                  },
                  child: const Text('Auto'),
                ),
              ]),
              if (!widget.pdf) ...[
                const SizedBox(height: 4),
                DropdownButtonFormField<String>(
                  initialValue: fonts.containsKey(s.get<String>('readerFont')) ? s.get<String>('readerFont') : 'serif',
                  decoration: const InputDecoration(labelText: 'Font', border: OutlineInputBorder()),
                  items: [for (final e in fonts.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) {
                    if (v != null) _set('readerFont', v);
                  },
                ),
                const SizedBox(height: 8),
                _slider('Size', s.get<int>('readerFontSize').toDouble(), 70, 220, 30, (v) => _set('readerFontSize', v.round()),
                    label: '${s.get<int>('readerFontSize')}%'),
                _slider('Line spacing', s.get<double>('readerLineHeight'), 1.0, 2.4, 14, (v) => _set('readerLineHeight', double.parse(v.toStringAsFixed(1)))),
                _slider('Margins', s.get<int>('readerMargin').toDouble(), 0, 20, 20, (v) => _set('readerMargin', v.round())),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Scroll instead of pages'),
                  value: s.get<String>('readerFlow') == 'scrolled',
                  onChanged: (v) => _set('readerFlow', v ? 'scrolled' : 'paginated'),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Justify text'),
                  value: s.get<bool>('readerJustify'),
                  onChanged: (v) => _set('readerJustify', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Hyphenation'),
                  value: s.get<bool>('readerHyphenate'),
                  onChanged: (v) => _set('readerHyphenate', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Vertical text for Japanese'),
                  subtitle: const Text('Applies when a book opens'),
                  value: s.get<bool>('readerVerticalJa'),
                  onChanged: (v) => _set('readerVerticalJa', v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Haptic page turns'),
                  value: s.get<bool>('pageTurnHaptics'),
                  onChanged: (v) => _set('pageTurnHaptics', v),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider(String title, double v, double min, double max, int div, ValueChanged<double> onChanged,
      {String? label}) {
    return Row(
      children: [
        SizedBox(width: 96, child: Text(title)),
        Expanded(child: Slider(value: v.clamp(min, max), min: min, max: max, divisions: div, onChanged: onChanged)),
        SizedBox(width: 48, child: Text(label ?? v.toStringAsFixed(v < 10 ? 1 : 0), textAlign: TextAlign.end)),
      ],
    );
  }
}
