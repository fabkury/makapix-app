import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:makapix_club/l10n/l10n.dart';
import 'package:makapix_club/ui/layout.dart';

import '../../models/country_names.dart';
import '../../models/pmd.dart';
import '../../models/post.dart';
import '../../models/post_stats.dart';
import 'common.dart';

/// The pieces the Artist Dashboard and an artwork's Statistics page are built from, so the two
/// read as one feature: cards, the two headline figures that switch one daily chart, and bar
/// lists.

const Color _cardColor = Color(0xFF1B1E22);
const Color _muted = Colors.white60;

// One color per figure, the same wherever the figure appears. Checked for color-blind
// separation and for contrast on [_cardColor].
const Color kViewsColor = Color(0xFF338CED);
const Color kImpressionsColor = Color(0xFFE76624);
const Color kReactionsColor = Color(0xFFE24D8B);

/// A figure with a daily series. Views and Impressions are separate figures, never summed or
/// stacked (server artwork-views D2/D17): the chart shows one of them at a time.
enum StatMetric {
  views(kViewsColor, Icons.visibility_outlined),
  impressions(kImpressionsColor, Icons.tv_outlined);

  const StatMetric(this.color, this.icon);
  final Color color;
  final IconData icon;

  int of(DailyViews d) => this == views ? d.views : d.impressions;
  String label(AppLocalizations l) => this == views ? l.statViews : l.statImpressions;
  String chartTitle(AppLocalizations l) =>
      this == views ? l.statsDailyViews : l.statsDailyImpressions;
  String hint(AppLocalizations l) => this == views ? l.statsViewsHint : l.statsImpressionsHint;
}

/// What a statistics screen shows of an artwork, from whichever list it was opened.
class StatsArtwork {
  final int id;
  final String sqid;
  final String title;
  final String artUrl;
  final int width;
  final int height;
  final int frameCount;
  final DateTime? createdAt;
  final int viewCount; // all-time
  final int impressionCount; // all-time

  const StatsArtwork({
    required this.id,
    required this.sqid,
    required this.title,
    required this.artUrl,
    required this.width,
    required this.height,
    required this.frameCount,
    required this.createdAt,
    required this.viewCount,
    required this.impressionCount,
  });

  StatsArtwork.ofPost(Post p)
      : this(
            id: p.id,
            sqid: p.sqid,
            title: p.title,
            artUrl: p.artUrl,
            width: p.width,
            height: p.height,
            frameCount: p.frameCount,
            createdAt: p.createdAt,
            viewCount: p.viewCount,
            impressionCount: p.impressionCount);

  StatsArtwork.ofPmd(PmdPostItem p)
      : this(
            id: p.id,
            sqid: p.sqid,
            title: p.title,
            artUrl: p.artUrl,
            width: p.width,
            height: p.height,
            frameCount: p.frameCount,
            createdAt: p.createdAt,
            viewCount: p.viewCount,
            impressionCount: p.impressionCount);
}

/// The scrolling column of cards both statistics pages are.
class StatsCardList extends StatelessWidget {
  final List<Widget> cards;
  const StatsCardList({super.key, required this.cards});

  @override
  Widget build(BuildContext context) => CenteredContent(
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(), // pull to refresh on a short page too
          padding: EdgeInsets.fromLTRB(12, 12, 12, 16 + MediaQuery.paddingOf(context).bottom),
          itemCount: cards.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, i) => cards[i],
        ),
      );
}

/// A titled card.
class StatsCard extends StatelessWidget {
  final String? title;

  /// The period or scope the card's figures cover.
  final String? subtitle;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  /// Extra room around the heading, for a card whose [padding] lets rows reach its edges.
  final EdgeInsetsGeometry headingPadding;
  final Widget child;
  const StatsCard({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    this.padding = const EdgeInsets.all(14),
    this.headingPadding = EdgeInsets.zero,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final heading = title;
    return Material(
      color: _cardColor,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (heading != null) ...[
            Padding(
              padding: headingPadding,
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(heading, style: Theme.of(context).textTheme.titleSmall),
                    if (subtitle != null)
                      Text(subtitle!, style: const TextStyle(color: _muted, fontSize: 12)),
                  ]),
                ),
                ?trailing,
              ]),
            ),
            const SizedBox(height: 10),
          ],
          child,
        ]),
      ),
    );
  }
}

/// A row of plain figures, each with its name under it.
class StatsFigures extends StatelessWidget {
  final List<(String label, int value)> figures;
  const StatsFigures(this.figures, {super.key});

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (label, value) in figures)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            // Scaled down where the name or the number is wider than its share of the row.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(children: [
                Text(statsCount(value),
                    style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
              ]),
            ),
          ),
        ),
    ]);
  }
}

/// Views and Impressions as two large cards, and under them the daily chart of whichever is
/// selected. Tapping a card selects it.
class StatsTrend extends StatelessWidget {
  final int views;
  final int impressions;
  final List<DailyViews> daily;
  final StatMetric metric;
  final ValueChanged<StatMetric> onMetric;
  const StatsTrend({
    super.key,
    required this.views,
    required this.impressions,
    required this.daily,
    required this.metric,
    required this.onMetric,
  });

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final m in StatMetric.values) ...[
            if (m != StatMetric.values.first) const SizedBox(width: 10),
            Expanded(
              child: _HeadlineCard(
                metric: m,
                value: m == StatMetric.views ? views : impressions,
                selected: m == metric,
                onTap: () => onMetric(m),
              ),
            ),
          ],
        ]),
      ),
      if (daily.isNotEmpty) ...[
        const SizedBox(height: 10),
        // A new key per figure: the day read out belongs to the chart it was touched on.
        _DailyChartCard(key: ValueKey(metric), metric: metric, daily: daily),
      ],
    ]);
  }
}

class _HeadlineCard extends StatelessWidget {
  final StatMetric metric;
  final int value;
  final bool selected;
  final VoidCallback onTap;
  const _HeadlineCard(
      {required this.metric, required this.value, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected
            ? Color.alphaBlend(metric.color.withValues(alpha: 0.16), _cardColor)
            : _cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
              color: selected ? metric.color : Colors.transparent, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('stats-metric-${metric.name}'),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(children: [
                  Icon(metric.icon, size: 18, color: metric.color),
                  const SizedBox(width: 6),
                  Text(metric.label(l10n), style: const TextStyle(fontSize: 13)),
                ]),
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(statsCount(value),
                    style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, height: 1.2)),
              ),
              const SizedBox(height: 2),
              Text(l10n.statsLast30Days, style: const TextStyle(color: _muted, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// One figure per day as plain bars. Touching, dragging along, or hovering over the chart reads
/// out a day in the heading.
class _DailyChartCard extends StatefulWidget {
  final StatMetric metric;
  final List<DailyViews> daily;
  const _DailyChartCard({super.key, required this.metric, required this.daily});

  @override
  State<_DailyChartCard> createState() => _DailyChartCardState();
}

class _DailyChartCardState extends State<_DailyChartCard> {
  int? _day;

  @override
  void didUpdateWidget(_DailyChartCard old) {
    super.didUpdateWidget(old);
    if (old.daily != widget.daily) _day = null;
  }

  // The server's days are UTC calendar days: the date is shown as sent, never converted.
  String _date(int i) {
    final d = DateTime.tryParse(widget.daily[i].date);
    return d == null
        ? widget.daily[i].date
        : DateFormat.MMMd(context.l10n.localeName).format(d);
  }

  String _readout(int i) =>
      '${_date(i)}: ${NumberFormat.decimalPattern(context.l10n.localeName).format(widget.metric.of(widget.daily[i]))}';

  void _select(int? day) {
    if (day != _day) setState(() => _day = day);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final values = [for (final d in widget.daily) widget.metric.of(d)];
    final top = values.fold(0, math.max);
    final day = _day;
    final last = values.length - 1;
    return StatsCard(
      title: widget.metric.chartTitle(l10n),
      subtitle: day == null ? l10n.statsLast30Days : _readout(day),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (WeekChange.of(values) case final change? when top > 0) ...[
          _WeekLine(change),
          const SizedBox(height: 12),
        ],
        if (top == 0)
          SizedBox(
            height: 96,
            child: Center(
              child: Text(l10n.statsNothingInPeriod,
                  textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
            ),
          )
        else ...[
          Semantics(
            label: widget.metric.chartTitle(l10n),
            value: day == null ? l10n.statsLast30Days : _readout(day),
            increasedValue: _readout(day == null ? last : math.min(day + 1, last)),
            decreasedValue: _readout(day == null ? last : math.max(day - 1, 0)),
            onIncrease: () => _select(day == null ? last : math.min(day + 1, last)),
            onDecrease: () => _select(day == null ? last : math.max(day - 1, 0)),
            child: _plot(values, top),
          ),
          const SizedBox(height: 4),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(_date(0), style: const TextStyle(fontSize: 11, color: _muted)),
            if (last > 0)
              Text(_date(last), style: const TextStyle(fontSize: 11, color: _muted)),
          ]),
        ],
        const SizedBox(height: 10),
        Text(widget.metric.hint(l10n), style: const TextStyle(fontSize: 12, color: _muted)),
      ]),
    );
  }

  Widget _plot(List<int> values, int top) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth;
        int dayAt(Offset p) =>
            (p.dx / width * values.length).floor().clamp(0, values.length - 1);
        return MouseRegion(
          onHover: (e) => _select(dayAt(e.localPosition)),
          onExit: (_) => _select(null),
          child: GestureDetector(
            key: const ValueKey('stats-chart'),
            behavior: HitTestBehavior.opaque,
            // A second tap on the same day goes back to the whole period.
            onTapUp: (d) {
              final at = dayAt(d.localPosition);
              _select(at == _day ? null : at);
            },
            onHorizontalDragStart: (d) => _select(dayAt(d.localPosition)),
            onHorizontalDragUpdate: (d) => _select(dayAt(d.localPosition)),
            child: CustomPaint(
              size: Size(width, 140),
              painter: _BarsPainter(
                values: values,
                max: niceChartMax(top),
                selected: _day,
                color: widget.metric.color,
                labelStyle: DefaultTextStyle.of(context)
                    .style
                    .merge(const TextStyle(fontSize: 11, color: _muted)),
                textScaler: MediaQuery.textScalerOf(context),
              ),
            ),
          ),
        );
      });
}

/// The chart's top line for a largest value of [top]: the next round number, always even, so
/// the middle line is a whole number too. Public for testing.
int niceChartMax(int top) {
  for (var unit = 1;; unit *= 10) {
    for (final m in const [2, 4, 6, 8, 10]) {
      if (m * unit >= top) return m * unit;
    }
  }
}

class _BarsPainter extends CustomPainter {
  final List<int> values;
  final int max;
  final int? selected;
  final Color color;
  final TextStyle labelStyle;
  final TextScaler textScaler;
  const _BarsPainter({
    required this.values,
    required this.max,
    required this.selected,
    required this.color,
    required this.labelStyle,
    required this.textScaler,
  });

  @override
  void paint(Canvas canvas, Size size) {
    TextPainter label(int v) => TextPainter(
        text: TextSpan(text: statsCount(v), style: labelStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler)
      ..layout();
    final topLabel = label(max), midLabel = label(max ~/ 2);
    // The scale's numbers sit above their lines, over the plot: the bars keep the full width.
    final head = topLabel.height + 2;
    final plot = size.height - head;
    final grid = Paint()
      ..color = Colors.white.withValues(alpha: 0.09)
      ..strokeWidth = 1;
    for (final y in [head, head + plot / 2, size.height - 0.5]) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    final slot = size.width / values.length;
    final gap = slot > 6 ? 2.0 : 1.0;
    if (selected case final i?) {
      canvas.drawRect(Rect.fromLTWH(i * slot, head, slot, plot),
          Paint()..color = Colors.white.withValues(alpha: 0.10));
    }
    for (var i = 0; i < values.length; i++) {
      if (values[i] <= 0) continue;
      // A day with anything at all is never invisible beside a very large one.
      final h = math.max(2.0, values[i] / max * plot);
      final bar = Rect.fromLTWH(i * slot + gap / 2, size.height - h, slot - gap, h);
      final r = Radius.circular(math.min(3, math.min(h, bar.width / 2)));
      canvas.drawRRect(
          RRect.fromRectAndCorners(bar, topLeft: r, topRight: r),
          Paint()
            ..color = selected == null || selected == i ? color : color.withValues(alpha: 0.4));
    }
    topLabel.paint(canvas, Offset.zero);
    // Over bars, the middle number needs its own ground to stay readable.
    final midAt = Offset(0, head + plot / 2 - midLabel.height - 1);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            (midAt & midLabel.size).inflate(1), const Radius.circular(2)),
        Paint()..color = _cardColor.withValues(alpha: 0.75));
    midLabel.paint(canvas, midAt);
    topLabel.dispose();
    midLabel.dispose();
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.values != values ||
      old.max != max ||
      old.selected != selected ||
      old.color != color ||
      old.labelStyle != labelStyle ||
      old.textScaler != textScaler;
}

/// "Last 7 full days: 120  +18% vs. the 7 days before".
class _WeekLine extends StatelessWidget {
  final WeekChange change;
  const _WeekLine(this.change);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ratio = change.ratio;
    // The sign says the direction, so color is never alone; a fall stays neutral.
    final percent = ratio == null
        ? null
        : NumberFormat.decimalPercentPattern(locale: l10n.localeName, decimalDigits: 0)
            .format(ratio);
    final up = ratio != null && (ratio * 100).round() > 0;
    return Wrap(
      spacing: 8,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(l10n.statsLastWeek(statsCount(change.current)), style: const TextStyle(fontSize: 13)),
        if (percent != null)
          Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: up ? '+$percent' : percent,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: up ? const Color(0xFF5BC98C) : Colors.white)),
              TextSpan(text: ' ${l10n.statsVsWeekBefore}'),
            ]),
            style: const TextStyle(fontSize: 12, color: _muted),
          ),
      ],
    );
  }
}

/// One entry of a [StatsBars] list. [mark] is a flag or an emoji before the label.
class StatsBar {
  final String? mark;
  final IconData? icon;
  final String label;
  final int count;
  const StatsBar({this.mark, this.icon, required this.label, required this.count});
}

/// Figures by category, largest first: name, number, share of [total], and a bar.
class StatsBars extends StatelessWidget {
  final List<StatsBar> bars;
  final int total;
  final Color color;
  const StatsBars({super.key, required this.bars, required this.total, required this.color});

  @override
  Widget build(BuildContext context) {
    final sum = bars.fold(0, (a, b) => a + b.count);
    // The server lists at most ten countries and leaves out views it could not place, so the
    // bars may not add up to the total; older days can add up to more.
    final whole = math.max(total, sum);
    final percent =
        NumberFormat.decimalPercentPattern(locale: context.l10n.localeName, decimalDigits: 0);
    // Something small is not nothing: "<1%", never "0%".
    String share(int n) => whole == 0
        ? ''
        : n > 0 && n / whole < 0.005
            ? '<${percent.format(0.01)}'
            : percent.format(n / whole);
    return Column(children: [
      for (final (i, b) in bars.indexed) ...[
        if (i > 0) const SizedBox(height: 10),
        MergeSemantics(
          child: Column(children: [
            Row(children: [
              if (b.mark case final mark? when mark.isNotEmpty) ...[
                Text(mark, style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
              ] else if (b.icon != null) ...[
                Icon(b.icon, size: 18, color: _muted),
                const SizedBox(width: 8),
              ],
              Expanded(child: Text(b.label)),
              const SizedBox(width: 8),
              Text(statsCount(b.count), style: const TextStyle(fontWeight: FontWeight.w600)),
              SizedBox(
                width: MediaQuery.textScalerOf(context).scale(46),
                child: Text(share(b.count),
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    style: const TextStyle(color: _muted, fontSize: 12)),
              ),
            ]),
            const SizedBox(height: 4),
            Container(
              height: 6,
              alignment: AlignmentDirectional.centerStart,
              decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(3)),
              child: FractionallySizedBox(
                widthFactor: whole == 0 ? 0 : b.count / whole,
                child: DecoratedBox(
                  decoration:
                      BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ]),
        ),
      ],
    ]);
  }
}

List<MapEntry<String, int>> _largestFirst(Map<String, int> m) =>
    m.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));

/// The three breakdown cards: countries and devices (views, last 30 days), reactions by emoji
/// (all-time). A breakdown with nothing in it is left out.
List<Widget> statsBreakdowns(
  BuildContext context, {
  required int views,
  required Map<String, int> countries,
  required Map<String, int> devices,
  required int reactions,
  required Map<String, int> emoji,
}) {
  final l10n = context.l10n;
  final language = l10n.localeName.split('_').first;
  IconData deviceIcon(String key) => switch (key) {
        'desktop' => Icons.computer_outlined,
        'tablet' => Icons.tablet_outlined,
        'player' => Icons.tv_outlined,
        'mobile' => Icons.smartphone_outlined,
        'app' || 'app_ios' || 'app_android' => Icons.install_mobile_outlined,
        _ => Icons.devices_other_outlined,
      };
  Widget card(String title, String period, int total, Color color, List<StatsBar> bars) =>
      StatsCard(
          title: title,
          subtitle: period,
          child: StatsBars(bars: bars, total: total, color: color));
  final byCountry = _largestFirst(countries);
  final byDevice = _largestFirst(devices);
  final byEmoji = _largestFirst(emoji);
  return [
    if (byCountry.isNotEmpty)
      card(l10n.statsByCountry, l10n.statsLast30Days, views, kViewsColor, [
        for (final e in byCountry)
          StatsBar(
              mark: countryFlag(e.key), label: countryName(e.key, language), count: e.value),
      ]),
    if (byDevice.isNotEmpty)
      card(l10n.statsByDevice, l10n.statsLast30Days, views, kViewsColor, [
        for (final e in byDevice)
          StatsBar(icon: deviceIcon(e.key), label: statsBucketLabel(e.key), count: e.value),
      ]),
    if (byEmoji.isNotEmpty)
      card(l10n.statsByEmoji, l10n.statsAllTime, reactions, kReactionsColor, [
        for (final e in byEmoji) StatsBar(mark: e.key, label: '', count: e.value),
      ]),
  ];
}

/// The top-bar button that chooses whose activity counts: everyone's, or signed-in members'.
class StatsAudienceButton extends StatelessWidget {
  final bool membersOnly;
  final ValueChanged<bool> onChanged;
  const StatsAudienceButton({super.key, required this.membersOnly, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return PopupMenuButton<bool>(
      tooltip: l10n.statsWhoCounts,
      icon: Icon(membersOnly ? Icons.filter_alt : Icons.filter_alt_outlined,
          color: membersOnly ? Theme.of(context).colorScheme.primary : null),
      onSelected: onChanged,
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: false, checked: !membersOnly, child: Text(l10n.statsEveryone)),
        CheckedPopupMenuItem(value: true, checked: membersOnly, child: Text(l10n.statsMembersOnly)),
      ],
    );
  }
}

/// The reminder that only signed-in members are counted; its cross counts everyone again.
class StatsAudienceChip extends StatelessWidget {
  final VoidCallback onClear;
  const StatsAudienceChip({super.key, required this.onClear});

  @override
  Widget build(BuildContext context) => Align(
        alignment: AlignmentDirectional.centerStart,
        child: InputChip(
          avatar: const Icon(Icons.filter_alt, size: 18),
          label: Text(context.l10n.statsMembersOnly),
          onDeleted: onClear,
          deleteButtonTooltipMessage: context.l10n.statsEveryone,
        ),
      );
}

/// A square artwork picture for a statistics list.
class StatsThumb extends StatelessWidget {
  final StatsArtwork artwork;
  final double size;
  const StatsThumb(this.artwork, {super.key, required this.size});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: ColoredBox(
          color: kArtworkBackdrop,
          child: SizedBox.square(
            dimension: size,
            child: PixelArtImage(
                url: artwork.artUrl,
                frameCount: artwork.frameCount,
                width: artwork.width,
                height: artwork.height),
          ),
        ),
      );
}
