// menu column down the left of the screen: the logo, then Road (the driving view), Navigate,
// Record, Settings and Gallery, with Exit at the bottom (Details is a switch on the Road screen). On a phone held upright it is a
// row along the bottom instead, without the logo or Exit
//
// every size is an Rv token times Rv.scale. Upright it is Rivian's floating pill tab bar; the current page has a short
// green bar under its icon

import 'dart:math' show max, min;

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';


// the green bar under the current page's icon, the buffer badge's dot and the pause sign's bars, in points
const _bar = 3.0, _dot = 6.0, _pauseW = 2.5, _pauseH = 9.0;

/// what Record shows under its name
sealed class RecordBadge {
  const RecordBadge();
}

/// keeping the last [length] ready: "● last 1:00"
class BufferBadge extends RecordBadge {
  final Duration length;
  const BufferBadge(this.length);
}

/// a clip running: red, "2:14" over "of 5:00", or over an amber "paused" while the camera
/// area is covered (the clip shows "Recording paused" then)
class RecordingBadge extends RecordBadge {
  final Duration length;
  final Duration cap;
  final bool paused;
  const RecordingBadge(this.length, this.cap, {this.paused = false});
}

/// a clip just written: "✓ Saved" over "2:14 clip"
class SavedBadge extends RecordBadge {
  final Duration length;
  const SavedBadge(this.length);
}

/// the menu's entries, top to bottom
enum MenuItem { road, navigate, record, settings, gallery, exit }

String menuItemLabel(MenuItem item) {
  switch (item) {
    case MenuItem.road:
      return 'Road';
    case MenuItem.navigate:
      return 'Navigate';
    case MenuItem.record:
      return 'Record';
    case MenuItem.settings:
      return 'Settings';
    case MenuItem.gallery:
      return 'Gallery';
    case MenuItem.exit:
      return 'Exit';
  }
}

/// the entry's icon; Road's is drawn instead (RoadIcon), this is only its stand-in
IconData menuItemIcon(MenuItem item) {
  switch (item) {
    case MenuItem.road:
      return Icons.straight;
    case MenuItem.navigate:
      return Icons.navigation_outlined;
    case MenuItem.record:
      return Icons.radio_button_checked;
    case MenuItem.settings:
      return Icons.settings_outlined;
    case MenuItem.gallery:
      return Icons.grid_view;
    case MenuItem.exit:
      return Icons.power_settings_new;
  }
}

/// Road's icon: a road running away into the distance, its edges closing in and a dashed
/// line up the middle
class RoadIcon extends StatelessWidget {
  final Color color;
  final double size;
  const RoadIcon({super.key, required this.color, required this.size});

  @override
  Widget build(BuildContext context) =>
      SizedBox.square(key: const ValueKey('roadIcon'), dimension: size, child: CustomPaint(painter: RoadIconPainter(color)));
}

class RoadIconPainter extends CustomPainter {
  final Color color;
  const RoadIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = max(1.5, w * 0.075);
    // the edges: wide at the bottom, narrow at the top
    canvas.drawLine(Offset(w * 0.12, h * 0.94), Offset(w * 0.38, h * 0.06), line);
    canvas.drawLine(Offset(w * 0.88, h * 0.94), Offset(w * 0.62, h * 0.06), line);
    // the centre dashes, shorter and thinner further away
    for (final (y0, y1, k) in const [(0.66, 0.90, 1.0), (0.36, 0.54, 0.85), (0.10, 0.24, 0.7)]) {
      canvas.drawLine(Offset(w * 0.5, h * y0), Offset(w * 0.5, h * y1), line..strokeWidth = max(1.2, w * 0.075 * k));
    }
  }

  @override
  bool shouldRepaint(RoadIconPainter old) => old.color != color;
}

class MenuRail extends StatelessWidget {
  /// the page showing now, highlighted; null on the plain driving view
  final MenuItem? active;

  /// the driving view is showing (plain or Details): Road is highlighted too
  final bool roadView;

  /// what Record shows under its name; it turns red while a clip runs
  final RecordBadge? record;

  final void Function(MenuItem item) onSelect;

  /// Exit at the bottom; phones leave it out (they have their own Home)
  final bool showExit;

  /// a row along the bottom (a phone held upright) rather than a column
  final bool horizontal;

  /// the phone's home bar under the row: the tabs sit above it
  final double bottomInset;

  /// the column's width in points (times Rv.scale)
  final double width;

  /// no longer used: the entries are spaced by Rv tokens
  final double? itemGap;

  /// no longer used: sizes come from Rv tokens times Rv.scale
  final bool phone;

  const MenuRail({
    super.key,
    this.active,
    this.roadView = false,
    this.record,
    required this.onSelect,
    this.showExit = true,
    this.horizontal = false,
    this.bottomInset = 0,
    this.width = Rv.rail,
    this.itemGap,
    this.phone = false,
  });

  List<MenuItem> get _pages => [
        MenuItem.road,
        MenuItem.navigate,
        MenuItem.record,
        MenuItem.settings,
        MenuItem.gallery,
      ];

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    if (horizontal) {
      // docked along the bottom, an iOS tab bar: the app's colour under a hairline, down to the screen's edge, the tabs
      // above the home bar (web/index.html's bottom band is this colour, so the two read as one)
      return Container(
        key: const ValueKey('menuRail'),
        decoration: const BoxDecoration(color: Rv.bg, border: Border(top: BorderSide(color: Rv.line))),
        padding: EdgeInsets.fromLTRB(Rv.s8 * k, 0, Rv.s8 * k, bottomInset),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: Rv.tabBar * k),
          // the tabs share the width and the full height: as big a target as the bar allows. Record keeps its badge's
          // line whether or not it has one, so the bar is one height
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final item in _pages) Expanded(child: _item(item, k))],
            ),
          ),
        ),
      );
    }
    final railWidth = width * k;
    final pad = EdgeInsets.fromLTRB(0, Rv.s12 * k, 0, Rv.s12 * k + MediaQuery.paddingOf(context).bottom);
    final count = _pages.length + (showExit ? 1 : 0);
    // shortcut: heights summed by hand from _item's parts; a change there must change these
    final entriesH = count * _entryH(k) + (record == null ? 0 : _recordExtra(k));
    final logoH = (Rv.logo + Rv.s8) * k;
    return Container(
      key: const ValueKey('menuRail'),
      width: railWidth,
      color: Rv.bg,
      padding: pad,
      child: LayoutBuilder(builder: (context, c) {
        final h = c.hasBoundedHeight ? c.maxHeight : logoH + entriesH;
        // a short screen drops the logo before the entries shrink
        final logo = h >= logoH + entriesH;
        // the same gap on every screen, the entries together under the logo; Exit stays at the bottom. Only a
        // screen too short for it closes the gap up
        final gap = min(Rv.s12 * k, max(0.0, (h - entriesH - (logo ? logoH : 0)) / count));
        return Column(
          children: [
            if (logo) ...[
              ClipRRect(
                // an app icon's corner: about a fifth of its size
                borderRadius: BorderRadius.circular(Rv.logo * 0.22 * k),
                child: Image.asset(
                  'assets/icons/riview_logo.png',
                  key: const ValueKey('menuLogo'),
                  width: Rv.logo * k,
                  height: Rv.logo * k,
                  filterQuality: FilterQuality.medium,
                ),
              ),
              SizedBox(height: Rv.s8 * k),
            ],
            // last resort: a screen too short even without the logo draws the entries a little smaller
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(children: [
                    for (final item in _pages) ...[
                      SizedBox(height: gap),
                      SizedBox(width: railWidth - Rv.s8 * k, child: _item(item, k)),
                    ],
                  ]),
                ),
              ),
            ),
            if (showExit) SizedBox(width: railWidth - Rv.s8 * k, child: _item(MenuItem.exit, k)),
          ],
        );
      }),
    );
  }

  /// a column entry's height: padding, icon, green bar, label (at least a finger)
  static double _entryH(double k) =>
      max(Rv.touch, Rv.s4 * 4 + Rv.icon + _bar + Rv.label.fontSize!) * k;

  /// the room Record keeps for its two badge lines
  static double _recordExtra(double k) => (Rv.s4 + Rv.s2 + 2 * Rv.label.fontSize!) * k;

  Widget _item(MenuItem item, double k) {
    final badge = item == MenuItem.record ? record : null;
    final on = item == active || (item == MenuItem.road && roadView);
    final color = badge is RecordingBadge
        ? Rv.red
        : on
            ? Rv.text
            : (item == MenuItem.exit ? Rv.text3 : Rv.text2);
    return InkWell(
      key: ValueKey('menu_${item.name}'),
      customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rControl * k)),
      onTap: () => onSelect(item),
      child: ConstrainedBox(
        // never smaller than a finger
        constraints: BoxConstraints(minHeight: Rv.touch * k),
        child: Padding(
          // tight, so the tab bar stays near Rv.tabBar and a short sideways phone needn't shrink the column; the bar's
          // icons keep s8 off its top edge
          // over a home bar the bar needs no bottom padding of its own: the home bar's inset is under it
          padding: EdgeInsets.fromLTRB(0, (horizontal ? Rv.s8 : Rv.s4) * k, 0, (horizontal && bottomInset > 0 ? 0 : Rv.s4) * k),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item == MenuItem.road)
                RoadIcon(color: color, size: Rv.icon * k)
              else
                Icon(menuItemIcon(item), color: color, size: Rv.icon * k),
              SizedBox(height: Rv.s4 * k),
              // the current page: a short green bar under its icon; its room is kept when off, so nothing moves
              AnimatedContainer(
                duration: Rv.fast,
                curve: Rv.curve,
                width: Rv.s16 * k,
                height: _bar * k,
                decoration: BoxDecoration(color: on ? Rv.accent : Colors.transparent, borderRadius: BorderRadius.circular(Rv.rPill)),
              ),
              SizedBox(height: Rv.s4 * k),
              // a narrow tab shrinks a long name rather than cutting it
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  menuItemLabel(item),
                  style: TextStyle(color: color, fontSize: Rv.label.fontSize! * k, fontWeight: on ? FontWeight.w700 : FontWeight.w600, height: 1.0),
                ),
              ),
              // Record's badge: a line upright (the tab bar keeps it, so nothing moves), two sideways. Sideways only a badge
              // takes room: without one (not connected, recording off) Record is spaced as every entry; with one, its
              // states all fill both lines, so recording, saving and the buffer move nothing
              if (item == MenuItem.record && (horizontal || badge != null)) ...[
                SizedBox(height: Rv.s4 * k),
                SizedBox(
                  height: (horizontal ? Rv.label.fontSize! : Rv.s2 + 2 * Rv.label.fontSize!) * k,
                  child: Align(alignment: Alignment.topCenter, child: badge == null ? null : _badge(badge, k)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(RecordBadge badge, double k) {
    TextStyle style(Color c, FontWeight w) =>
        TextStyle(color: c, fontSize: Rv.label.fontSize! * k, fontWeight: w, height: 1.0, fontFeatures: const [FontFeature.tabularFigures()]);
    final gap = SizedBox(width: Rv.s4 * k, height: Rv.s2 * k);
    final lines = switch (badge) {
      BufferBadge(:final length) => <Widget>[
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: _dot * k,
              height: _dot * k,
              decoration: const BoxDecoration(color: Rv.text3, shape: BoxShape.circle),
            ),
            gap,
            // the column's two lines filled, as a running clip fills them, so no blank room sits under Record
            Text(horizontal ? 'last ${formatRecordingTime(length)}' : 'last', style: style(Rv.text3, FontWeight.w600)),
          ]),
          if (!horizontal) ...[gap, Text(formatRecordingTime(length), style: style(Rv.text3, FontWeight.w600))],
        ],
      RecordingBadge(:final length, :final cap, :final paused) => <Widget>[
          Text(formatRecordingTime(length), key: const ValueKey('recordTime'), style: style(Rv.red, FontWeight.w800)),
          gap,
          if (paused)
            Row(key: const ValueKey('recordPaused'), mainAxisSize: MainAxisSize.min, children: [
              // the pause sign, drawn: two bars
              for (final bar in [0, 1]) ...[
                Container(
                  width: _pauseW * k,
                  height: _pauseH * k,
                  decoration: BoxDecoration(color: Rv.orange, borderRadius: BorderRadius.circular(Rv.rPill)),
                ),
                SizedBox(width: (bar == 0 ? Rv.s2 : Rv.s4) * k),
              ],
              Text('paused', style: style(Rv.orange, FontWeight.w700)),
            ])
          else
            Text('of ${formatRecordingTime(cap)}', style: style(Rv.text3, FontWeight.w600)),
        ],
      SavedBadge(:final length) => <Widget>[
          Text('✓ Saved', key: const ValueKey('recordSaved'), style: style(Rv.accent, FontWeight.w800)),
          gap,
          Text('${formatRecordingTime(length)} clip', style: style(Rv.text3, FontWeight.w600)),
        ],
    };
    // the tab bar has room for one line: the lines side by side; the column stacks them
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: horizontal
          ? Row(mainAxisSize: MainAxisSize.min, children: lines)
          : Column(mainAxisSize: MainAxisSize.min, children: lines),
    );
  }
}

/// "2:14", or "1:02:14" past an hour
String formatRecordingTime(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
