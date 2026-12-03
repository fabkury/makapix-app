// The Emoji tool's picker (ADR 0059): a tab per Unicode group, the recently used emoji, and a
// search by name in the app's language. Pops with the picked emoji's id (EmojiLibrary.ids).

import 'package:flutter/material.dart';

import 'package:makapix_club/l10n/l10n.dart';
import 'emoji_library.dart';

class EmojiPickerPage extends StatefulWidget {
  const EmojiPickerPage({super.key, required this.library, required this.recents, required this.languageCode, this.currentId});

  final EmojiLibrary library;

  /// Recently used emoji ids, newest first.
  final List<String> recents;
  final String languageCode;
  final String? currentId;

  @override
  State<EmojiPickerPage> createState() => _EmojiPickerPageState();
}

class _EmojiPickerPageState extends State<EmojiPickerPage> {
  final _search = TextEditingController();
  EmojiNames? _names;
  late final List<int> _recents;
  late int _tab; // -1 = Recent, else an index into library.groups

  @override
  void initState() {
    super.initState();
    final lib = widget.library;
    _recents = [
      for (final id in widget.recents)
        if (lib.indexOf(id) case final int i) i,
    ];
    _tab = _recents.isEmpty ? 0 : -1;
    lib.names(widget.languageCode).then((n) {
      if (mounted) setState(() => _names = n);
    }).catchError((Object _) {
      // Without names the picker still works; only search finds nothing.
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _groupName(AppLocalizations l, String id) => switch (id) {
        'smileys' => l.emojiGroupSmileys, // l10n-ignore: group id
        'people' => l.emojiGroupPeople, // l10n-ignore: group id
        'nature' => l.emojiGroupNature, // l10n-ignore: group id
        'food' => l.emojiGroupFood, // l10n-ignore: group id
        'travel' => l.emojiGroupTravel, // l10n-ignore: group id
        'activities' => l.emojiGroupActivities, // l10n-ignore: group id
        'objects' => l.emojiGroupObjects, // l10n-ignore: group id
        'flags' => l.emojiGroupFlags, // l10n-ignore: group id
        _ => l.emojiGroupSymbols,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final lib = widget.library;
    final query = _search.text.trim();
    final List<int> shown;
    if (query.isNotEmpty) {
      shown = _names?.search(query) ?? const [];
    } else if (_tab < 0) {
      shown = _recents;
    } else {
      final g = lib.groups[_tab];
      shown = [for (var i = 0; i < g.count; i++) g.start + i];
    }
    return Scaffold(
      appBar: AppBar(title: Text(l10n.emojiPickerTitle)),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: TextField(
              key: const ValueKey('emoji-search'),
              controller: _search,
              autocorrect: false,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: MaterialLocalizations.of(context).deleteButtonTooltip,
                        onPressed: () => setState(_search.clear),
                      ),
                hintText: l10n.emojiSearchHint,
                filled: true,
                fillColor: const Color(0xFF24282D),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (query.isEmpty)
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  if (_recents.isNotEmpty)
                    _tabButton(-1, l10n.emojiRecent, const Icon(Icons.history, size: 22, color: Colors.white)),
                  for (var g = 0; g < lib.groups.length; g++)
                    if (lib.groups[g].count > 0)
                      _tabButton(
                        g,
                        _groupName(l10n, lib.groups[g].id),
                        SizedBox(width: 24, height: 24, child: CustomPaint(painter: EmojiSpritePainter(lib.sprite(lib.groups[g].start)))),
                      ),
                ],
              ),
            ),
          Expanded(
            child: shown.isEmpty
                ? Center(
                    child: Text(query.isEmpty ? '' : l10n.emojiNoResults, style: const TextStyle(color: Colors.white60)))
                : GridView.builder(
                    key: ValueKey('emoji-grid-${query.isEmpty ? _tab : 'search'}'), // l10n-ignore: widget key
                    padding: const EdgeInsets.all(8),
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 52),
                    itemCount: shown.length,
                    itemBuilder: (_, k) => _cell(shown[k]),
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
            child: Text(l10n.emojiCredit, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Colors.white54)),
          ),
        ]),
      ),
    );
  }

  Widget _tabButton(int tab, String name, Widget icon) {
    final on = _tab == tab;
    return Tooltip(
      message: name,
      child: InkWell(
        key: ValueKey('emoji-tab-$tab'), // l10n-ignore: widget key
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _tab = tab),
        child: Container(
          width: 44,
          margin: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
          decoration: BoxDecoration(
            color: on ? const Color(0xFF3A4048) : null,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: on ? Colors.white70 : Colors.transparent),
          ),
          alignment: Alignment.center,
          child: Semantics(label: name, selected: on, child: icon),
        ),
      ),
    );
  }

  Widget _cell(int i) {
    final lib = widget.library;
    final name = _names?.names[i] ?? '';
    final label = name.isEmpty ? lib.glyph(i) : name;
    final current = lib.ids[i] == widget.currentId;
    return Tooltip(
      message: label,
      child: InkWell(
        key: ValueKey('emoji-${lib.ids[i]}'), // l10n-ignore: widget key
        borderRadius: BorderRadius.circular(6),
        onTap: () => Navigator.of(context).pop(lib.ids[i]),
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: current ? Colors.white70 : Colors.transparent),
          ),
          padding: const EdgeInsets.all(6),
          child: Semantics(
            label: label,
            button: true,
            child: RepaintBoundary(child: CustomPaint(painter: EmojiSpritePainter(lib.sprite(i)), size: Size.infinite)),
          ),
        ),
      ),
    );
  }
}
