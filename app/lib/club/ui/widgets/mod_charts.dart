import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat, NumberFormat;
import 'package:makapix_club/l10n/l10n.dart';

import '../../models/mod_dashboard.dart';
import 'common.dart';
import 'stats_widgets.dart';

/// The charts of the moderator dashboard. They follow the Artist Dashboard's look (plain bars
/// on a card, one figure per chart, a headline tile selects the figure) so the two read as
/// one family.

const Color _cardColor = Color(0xFF1B1E22);
const Color _muted = Colors.white60;
const Color kUpColor = Color(0xFF5BC98C);

// One color per figure, the same on every tab.
const Color kSignupsColor = Color(0xFF9B7BE8);
const Color kPostsColor = Color(0xFF338CED);
const Color kCommentsColor = Color(0xFF2BB3A3);
const Color kActiveColor = Color(0xFFE0A23B);
const Color kVisitorsColor = Color(0xFF4FB6D6);
const Color kErrorsColor = Color(0xFFE5645A);

/// A day of a server series (`YYYY-MM-DD`, a UTC calendar day) as "Dec 6": shown as sent,
/// never converted.
String modDayLabel(BuildContext context, String date) {
  final d = DateTime.tryParse(date);
  return d == null ? date : DateFormat.MMMd(context.l10n.localeName).format(d);
}

String modPercent(BuildContext context, double ratio) {
  final text = NumberFormat.decimalPercentPattern(locale: context.l10n.localeName, decimalDigits: 0)
      .format(ratio);
  return (ratio * 100).round() > 0 ? '+$text' : text;
}

/// "+18%": a rise in green, a fall in the neutral color (the sign says the direction, so
/// color is never alone). Nothing when there is no period to compare with.
class ChangeBadge extends StatelessWidget {
  final MetricChange? change;
  final double fontSize;
  const ChangeBadge(this.change, {super.key, this.fontSize = 12});

  @override
  Widget build(BuildContext context) {
    final ratio = change?.ratio;
    if (ratio == null) return const SizedBox.shrink();
    final up = (ratio * 100).round() > 0;
    return Text(modPercent(context, ratio),
        style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            color: up ? kUpColor : Colors.white70));
  }
}

/// A headline figure: name, number, change, and optionally a small line of its days. With
/// [onTap] and [selected] it is one of a row of tiles that switch a chart.
class ModKpiTile extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final int value;
  final MetricChange? change;
  final List<int>? spark;
  final bool selected;
  final VoidCallback? onTap;
  const ModKpiTile({
    super.key,
    required this.label,
    required this.icon,
    required this.color,
    required this.value,
    this.change,
    this.spark,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final line = spark;
    return Semantics(
      button: onTap != null,
      selected: selected,
      child: Material(
        color: selected ? Color.alphaBlend(color.withValues(alpha: 0.16), _cardColor) : _cardColor,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: selected ? color : Colors.transparent, width: 1.5),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // Scaled down where the name is wider than the tile.
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: AlignmentDirectional.centerStart,
                child: Row(children: [
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(fontSize: 12, height: 1.15)),
                ]),
              ),
              const SizedBox(height: 4),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(statsCount(value),
                        style: const TextStyle(
                            fontSize: 24, fontWeight: FontWeight.w700, height: 1.2)),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: ChangeBadge(change),
                ),
              ]),
              if (line != null && line.length > 1) ...[
                const SizedBox(height: 6),
                ExcludeSemantics(
                  child: CustomPaint(
                    size: const Size(double.infinity, 26),
                    painter: _SparkPainter(line, color),
                  ),
                ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  final List<int> values;
  final Color color;
  const _SparkPainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final top = math.max(1, values.fold(0, math.max));
    final step = size.width / (values.length - 1);
    Offset at(int i) => Offset(i * step, size.height - 2 - values[i] / top * (size.height - 4));
    final line = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length; i++) {
      line.lineTo(at(i).dx, at(i).dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = color.withValues(alpha: 0.16));
    canvas.drawPath(
        line,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeJoin = StrokeJoin.round);
    canvas.drawCircle(at(values.length - 1), 2.4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparkPainter old) => old.values != values || old.color != color;
}

/// Tiles laid out [columns] to a row, the rows of one height.
class ModTileGrid extends StatelessWidget {
  final List<Widget> tiles;
  final int columns;
  const ModTileGrid({super.key, required this.tiles, this.columns = 2});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += columns) {
      if (i > 0) rows.add(const SizedBox(height: 10));
      rows.add(IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var c = 0; c < columns; c++) ...[
            if (c > 0) const SizedBox(width: 10),
            Expanded(child: i + c < tiles.length ? tiles[i + c] : const SizedBox.shrink()),
          ],
        ]),
      ));
    }
    return Column(children: rows);
  }
}

/// One figure per day or hour as plain bars. Touching, dragging along, or hovering over the
/// chart reads out one bar in the heading.
class ModSeriesCard extends StatefulWidget {
  final String title;

  /// The period, shown under the title while no bar is selected.
  final String period;

  /// What each bar stands for ("Dec 6", "14:00"), for the readout and the two edge labels.
  final List<String> labels;
  final List<int> values;
  final Color color;

  /// A line above the chart, e.g. the change against the period before.
  final Widget? lead;
  final String? hint;
  final String emptyText;
  const ModSeriesCard({
    super.key,
    required this.title,
    required this.period,
    required this.labels,
    required this.values,
    required this.color,
    required this.emptyText,
    this.lead,
    this.hint,
  });

  @override
  State<ModSeriesCard> createState() => _ModSeriesCardState();
}

class _ModSeriesCardState extends State<ModSeriesCard> {
  int? _at;

  @override
  void didUpdateWidget(ModSeriesCard old) {
    super.didUpdateWidget(old);
    if (old.values != widget.values) _at = null;
  }

  String _readout(int i) =>
      '${widget.labels[i]}: ${NumberFormat.decimalPattern(context.l10n.localeName).format(widget.values[i])}';

  void _select(int? i) {
    if (i != _at) setState(() => _at = i);
  }

  @override
  Widget build(BuildContext context) {
    final values = widget.values;
    final top = values.fold(0, math.max);
    final at = _at;
    final last = values.length - 1;
    return StatsCard(
      title: widget.title,
      subtitle: at == null || at > last ? widget.period : _readout(at),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (widget.lead != null && top > 0) ...[widget.lead!, const SizedBox(height: 12)],
        if (top == 0)
          SizedBox(
            height: 96,
            child: Center(
              child: Text(widget.emptyText,
                  textAlign: TextAlign.center, style: const TextStyle(color: _muted)),
            ),
          )
        else ...[
          Semantics(
            label: widget.title,
            value: at == null ? widget.period : _readout(at),
            increasedValue: _readout(at == null ? last : math.min(at + 1, last)),
            decreasedValue: _readout(at == null ? last : math.max(at - 1, 0)),
            onIncrease: () => _select(at == null ? last : math.min(at + 1, last)),
            onDecrease: () => _select(at == null ? last : math.max(at - 1, 0)),
            child: LayoutBuilder(builder: (context, box) {
              final width = box.maxWidth;
              int barAt(Offset p) => (p.dx / width * values.length).floor().clamp(0, last);
              return MouseRegion(
                onHover: (e) => _select(barAt(e.localPosition)),
                onExit: (_) => _select(null),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (d) {
                    final i = barAt(d.localPosition);
                    _select(i == _at ? null : i);
                  },
                  onHorizontalDragStart: (d) => _select(barAt(d.localPosition)),
                  onHorizontalDragUpdate: (d) => _select(barAt(d.localPosition)),
                  child: CustomPaint(
                    size: Size(width, 132),
                    painter: _BarsPainter(
                      values: values,
                      max: niceChartMax(top),
                      selected: at,
                      color: widget.color,
                      labelStyle: DefaultTextStyle.of(context)
                          .style
                          .merge(const TextStyle(fontSize: 11, color: _muted)),
                      textScaler: MediaQuery.textScalerOf(context),
                    ),
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 4),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(widget.labels.first, style: const TextStyle(fontSize: 11, color: _muted)),
            if (last > 0)
              Text(widget.labels.last, style: const TextStyle(fontSize: 11, color: _muted)),
          ]),
        ],
        if (widget.hint != null) ...[
          const SizedBox(height: 10),
          Text(widget.hint!, style: const TextStyle(fontSize: 12, color: _muted)),
        ],
      ]),
    );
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
    if (selected case final i? when i < values.length) {
      canvas.drawRect(Rect.fromLTWH(i * slot, head, slot, plot),
          Paint()..color = Colors.white.withValues(alpha: 0.10));
    }
    for (var i = 0; i < values.length; i++) {
      if (values[i] <= 0) continue;
      // A bar with anything at all is never invisible beside a very large one.
      final h = math.max(2.0, values[i] / max * plot);
      final bar = Rect.fromLTWH(i * slot + gap / 2, size.height - h, slot - gap, h);
      final r = Radius.circular(math.min(3, math.min(h, bar.width / 2)));
      canvas.drawRRect(
          RRect.fromRectAndCorners(bar, topLeft: r, topRight: r),
          Paint()
            ..color = selected == null || selected == i ? color : color.withValues(alpha: 0.4));
    }
    topLabel.paint(canvas, Offset.zero);
    final midAt = Offset(0, head + plot / 2 - midLabel.height - 1);
    canvas.drawRRect(
        RRect.fromRectAndRadius((midAt & midLabel.size).inflate(1), const Radius.circular(2)),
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

/// One part of a [ModMixBar].
class MixPart {
  final String label;
  final int count;
  final Color color;
  const MixPart(this.label, this.count, this.color);
}

/// What a whole is made of: one bar split by share, and under it each part's name and
/// number. Parts with nothing are left out.
class ModMixBar extends StatelessWidget {
  final List<MixPart> parts;
  const ModMixBar(this.parts, {super.key});

  @override
  Widget build(BuildContext context) {
    final shown = [for (final p in parts) if (p.count > 0) p];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ExcludeSemantics(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: Row(children: [
              for (final (i, p) in shown.indexed) ...[
                if (i > 0) const SizedBox(width: 2),
                Expanded(flex: p.count, child: ColoredBox(color: p.color)),
              ],
            ]),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(spacing: 12, runSpacing: 4, children: [
        for (final p in shown)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: p.color, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 5),
            Text('${p.label} ${statsCount(p.count)}',
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ]),
      ]),
    ]);
  }
}

/// A section's name between groups of cards.
class ModSectionHeader extends StatelessWidget {
  final String title;
  final IconData icon;
  const ModSectionHeader(this.title, this.icon, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 10, 2, 0),
        child: Semantics(
          header: true,
          child: Row(children: [
            Icon(icon, size: 18, color: Colors.white70),
            const SizedBox(width: 8),
            Text(title, style: Theme.of(context).textTheme.titleMedium),
          ]),
        ),
      );
}
