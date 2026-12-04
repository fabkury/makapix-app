// The Emoji tool's picker (ADR 0059): a tab per Unicode group, the recently used emoji, and a
// search by name in the app's language. Pops with the picked emoji's id (EmojiLibrary.ids).
//
// The sections are the pages of a PageView: a horizontal swipe moves to the neighboring section
// and stops at the two ends; a tap on a section's tab jumps straight to it. While a search is
// typed the pages are kept offstage, so clearing it returns to the section it left.

import 'dart:ui' show PointerDeviceKind;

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

  /// The sections in page order: Recent (when there is any), then every group that has emoji.
  late final List<int> _pages;
  late final PageController _pager;
  final _strip = ScrollController();

  static const _tabExtent = 46.0; // a tab button and its margins
  static const _stripPad = 8.0;

  @override
  void initState() {
    super.initState();
    final lib = widget.library;
    _recents = [
      for (final id in widget.recents)
        if (lib.indexOf(id) case final int i) i,
    ];
    _pages = [
      if (_recents.isNotEmpty) -1,
      for (var g = 0; g < lib.groups.length; g++)
        if (lib.groups[g].count > 0) g,
    ];
    _tab = _pages.isEmpty ? 0 : _pages.first;
    _pager = PageController();
    lib.names(widget.languageCode).then((n) {
      if (mounted) setState(() => _names = n);
    }).catchError((Object _) {
      // Without names the picker still works; only search finds nothing.
    });
  }

  @override
  void dispose() {
    _search.dispose();
    _pager.dispose();
    _strip.dispose();
    super.dispose();
  }

  /// A tap on a tab: straight to that section, with no slide over the ones in between.
  void _openTab(int tab) {
    final page = _pages.indexOf(tab);
    if (page < 0) return;
    if (_pager.hasClients) _pager.jumpToPage(page);
    _showTab(tab);
  }

  /// The section in view changed (a swipe settled past halfway, or a tab was tapped).
  void _showTab(int tab) {
    if (tab != _tab) setState(() => _tab = tab);
    _revealTab(tab);
  }

  /// Scrolls the tab strip just far enough that [tab]'s button is fully in view.
  void _revealTab(int tab) {
    final page = _pages.indexOf(tab);
    if (page < 0 || !_strip.hasClients) return;
    final pos = _strip.position;
    final lead = _stripPad + page * _tabExtent;
    final trail = lead + _tabExtent;
    double? target;
    if (lead - _stripPad < pos.pixels) {
      target = lead - _stripPad;
    } else if (trail + _stripPad > pos.pixels + pos.viewportDimension) {
      target = trail + _stripPad - pos.viewportDimension;
    }
    if (target == null) return;
    _strip.animateTo(target.clamp(pos.minScrollExtent, pos.maxScrollExtent),
        duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }

  List<int> _section(int tab) {
    if (tab < 0) return _recents;
    final g = widget.library.groups[tab];
    return [for (var i = 0; i < g.count; i++) g.start + i];
  }

  Widget _grid(List<int> shown, Key key) => GridView.builder(
        key: key,
        padding: const EdgeInsets.all(8),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 52),
        itemCount: shown.length,
        itemBuilder: (_, k) => _cell(shown[k]),
      );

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
    final searching = query.isNotEmpty;
    final found = searching ? (_names?.search(query) ?? const <int>[]) : const <int>[];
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
                controller: _strip,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: _stripPad),
                children: [
                  for (final t in _pages)
                    if (t < 0)
                      _tabButton(-1, l10n.emojiRecent, const Icon(Icons.history, size: 22, color: Colors.white))
                    else
                      _tabButton(
                        t,
                        _groupName(l10n, lib.groups[t].id),
                        SizedBox(width: 24, height: 24, child: CustomPaint(painter: EmojiSpritePainter(lib.sprite(lib.groups[t].start)))),
                      ),
                ],
              ),
            ),
          Expanded(
            child: Stack(children: [
              // Kept alive (offstage) under a search, so the section and its scroll offset survive.
              Offstage(
                offstage: searching,
                child: ScrollConfiguration(
                  // Mouse drags page too, as they scroll the editor's strips (StripScroller).
                  behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
                  child: PageView.builder(
                    key: const ValueKey('emoji-pages'),
                    controller: _pager,
                    itemCount: _pages.length,
                    onPageChanged: (p) => _showTab(_pages[p]),
                    itemBuilder: (_, p) => _grid(
                      _section(_pages[p]),
                      PageStorageKey('emoji-grid-${_pages[p]}'), // l10n-ignore: widget key
                    ),
                  ),
                ),
              ),
              if (searching)
                found.isEmpty
                    ? Center(child: Text(l10n.emojiNoResults, style: const TextStyle(color: Colors.white60)))
                    : _grid(found, const ValueKey('emoji-grid-search')),
            ]),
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
        onTap: () => _openTab(tab),
        child: Container(
          width: _tabExtent - 2,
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
