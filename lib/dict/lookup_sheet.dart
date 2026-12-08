import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/models.dart';
import '../core/native.dart';
import 'dictionary_service.dart';

/// Definition in a bottom sheet over the page. Drag up for the full entry;
/// tabs when several dictionaries match.
Future<void> showLookupSheet(
  BuildContext context, {
  required String selected,
  required String following,
  required String sentence,
  required String lang,
  int? bookId,
  Locator? locator,
}) {
  final app = AppServices.I;
  final result = app.dict.lookup(selected, following: following, lang: lang);
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.42,
      minChildSize: 0.25,
      maxChildSize: 0.92,
      builder: (ctx, scroll) => _LookupBody(
        result: result,
        sentence: sentence,
        bookId: bookId,
        locator: locator,
        scroll: scroll,
      ),
    ),
  );
}

class _LookupBody extends StatefulWidget {
  const _LookupBody({required this.result, required this.sentence, this.bookId, this.locator, required this.scroll});
  final LookupResult result;
  final String sentence;
  final int? bookId;
  final Locator? locator;
  final ScrollController scroll;

  @override
  State<_LookupBody> createState() => _LookupBodyState();
}

class _LookupBodyState extends State<_LookupBody> with SingleTickerProviderStateMixin {
  final Set<String> _saved = {};
  bool _speaking = false;

  AppServices get app => AppServices.I;

  Future<void> _speak(String text) async {
    setState(() => _speaking = true);
    try {
      await app.tts.speakPreview(text, widget.result.lang);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Could not speak: $e')));
    } finally {
      if (mounted) setState(() => _speaking = false);
    }
  }

  void _save(DictHit h) {
    app.dict.saveWord(
      term: h.term,
      reading: h.reading,
      definition: plainDefinition(h),
      sentence: widget.sentence,
      bookId: widget.bookId,
      locator: widget.locator,
      lang: widget.result.lang,
    );
    HapticFeedback.lightImpact();
    setState(() => _saved.add('${h.dictName}|${h.term}'));
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final theme = Theme.of(context);
    final groups = r.byDict;
    final actions = Wrap(
      spacing: 8,
      children: [
        ActionChip(
          avatar: const Icon(Icons.open_in_new, size: 18),
          label: const Text('Other apps'),
          onPressed: () => Native.processText(r.query),
        ),
        if (app.settings.get<bool>('onlineLookup'))
          ActionChip(
            avatar: const Icon(Icons.public, size: 18),
            label: const Text('Wiktionary'),
            onPressed: () => Native.openUrl('https://en.wiktionary.org/wiki/${Uri.encodeComponent(r.query)}'),
          ),
        ActionChip(
          avatar: const Icon(Icons.copy, size: 18),
          label: const Text('Copy'),
          onPressed: () => Clipboard.setData(ClipboardData(text: r.query)),
        ),
      ],
    );

    if (r.hits.isEmpty) {
      return ListView(
        controller: widget.scroll,
        padding: const EdgeInsets.all(20),
        children: [
          Text(r.query, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text(
            app.dict.hasAny
                ? 'No entry found in your offline dictionaries.'
                : 'No offline dictionaries yet. Add one in Settings → Dictionaries '
                    '(StarDict, Yomitan, Wiktionary extracts from kaikki.org, or CC-CEDICT).',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 16),
          actions,
        ],
      );
    }

    return DefaultTabController(
      length: groups.length,
      child: Column(
        children: [
          if (groups.length > 1)
            TabBar(isScrollable: true, tabs: [for (final k in groups.keys) Tab(text: k)]),
          Expanded(
            child: TabBarView(
              children: [
                for (final entry in groups.entries)
                  ListView(
                    controller: groups.length == 1 ? widget.scroll : null,
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                    children: [
                      for (final h in entry.value.take(6)) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(h.term, style: theme.textTheme.headlineSmall),
                                  if (h.reading != null && h.reading!.isNotEmpty)
                                    Text(h.reading!, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.primary)),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Speak',
                              onPressed: _speaking ? null : () => _speak(h.term),
                              icon: const Icon(Icons.volume_up_outlined),
                            ),
                            IconButton(
                              tooltip: 'Save to vocabulary',
                              onPressed: _saved.contains('${h.dictName}|${h.term}') ? null : () => _save(h),
                              icon: Icon(_saved.contains('${h.dictName}|${h.term}') ? Icons.bookmark_added : Icons.bookmark_add_outlined),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        SelectableText(plainDefinition(h), style: theme.textTheme.bodyLarge),
                        const Divider(height: 28),
                      ],
                      actions,
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
