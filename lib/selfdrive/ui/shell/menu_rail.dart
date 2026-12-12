// menu column down the left of the screen: the logo, then Road (the driving view), Navigate,
// Record, Settings and Gallery, with Exit at the bottom (Details is a switch on the Road screen). On a phone held upright it is a
// row along the bottom instead, without the logo or Exit
//
// sizes are in the redesign mockup's pixels (a 1920x1000 screen), scaled by `unit`

import 'dart:math' show max;

import 'package:flutter/material.dart';

/// width of the column in mockup pixels
const menuRailWidth = 150.0;

const _railColor = Color(0xFF0E0F10);
const _itemColor = Color(0xFFE6E6E6);
const _activeBackground = Color(0x1AFFFFFF);
const _recordColor = Color(0xFFFF4D4D);
const _exitColor = Color(0xFFA6A6A6);

const _noteColor = Color(0xFF9A9A9A);
const _savedColor = Color(0xFF3ADB6D);
const _pausedColor = Color(0xFFFFB020);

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
  final double unit;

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

  /// room left under the row for the phone's home bar; the row's colour fills it
  final double bottomInset;

  /// the column's width in mockup pixels
  final double width;

  /// the room under each entry in the column, in points; null: 4 mockup pixels
  final double? itemGap;

  /// a phone, either way up: iOS tab bar type (11 pt labels, notes at least 11 pt) rather than the mockup's
  final bool phone;

  const MenuRail({
    super.key,
    required this.unit,
    this.active,
    this.roadView = false,
    this.record,
    required this.onSelect,
    this.showExit = true,
    this.horizontal = false,
    this.bottomInset = 0,
    this.width = menuRailWidth,
    this.itemGap,
    this.phone = false,
  });

  /// a text size: the mockup's scaled, or on a phone at least 11 pt (the mockup's 17 px note is 11)
  double _text(double size) => phone ? max(11, size * 11 / 17) : size * unit;

  List<MenuItem> get _pages => [
        MenuItem.road,
        MenuItem.navigate,
        MenuItem.record,
        MenuItem.settings,
        MenuItem.gallery,
      ];

  @override
  Widget build(BuildContext context) {
    if (horizontal) {
      return Container(
        key: const ValueKey('menuRail'),
        color: _railColor,
        padding: EdgeInsets.fromLTRB(6 * unit, 8 * unit, 6 * unit, 8 * unit + bottomInset),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          // the tabs share the width: as big a target as the row allows
          children: [for (final item in _pages) Expanded(child: _item(item))],
        ),
      );
    }
    return Container(
      key: const ValueKey('menuRail'),
      width: width * unit,
      color: _railColor,
      padding: EdgeInsets.fromLTRB(0, 14 * unit, 0, 20 * unit),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(26 * unit),
            child: Image.asset(
              'assets/icons/riview_logo.png',
              key: const ValueKey('menuLogo'),
              width: (width - 30) * unit,
              height: (width - 30) * unit,
              filterQuality: FilterQuality.medium,
            ),
          ),
          SizedBox(height: 10 * unit),
          // a short screen scrolls the entries rather than overflowing
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                children: [for (final item in _pages) _item(item)],
              ),
            ),
          ),
          if (showExit) _item(MenuItem.exit),
        ],
      ),
    );
  }

  Widget _item(MenuItem item) {
    final badge = item == MenuItem.record ? record : null;
    final color = badge is RecordingBadge ? _recordColor : (item == MenuItem.exit ? _exitColor : _itemColor);
    final on = item == active || (item == MenuItem.road && roadView);
    return Padding(
      padding: horizontal ? EdgeInsets.symmetric(horizontal: 3 * unit) : EdgeInsets.only(bottom: itemGap ?? 4 * unit),
      child: Material(
        color: on ? _activeBackground : Colors.transparent,
        borderRadius: BorderRadius.circular(22 * unit),
        child: InkWell(
          key: ValueKey('menu_${item.name}'),
          borderRadius: BorderRadius.circular(22 * unit),
          onTap: () => onSelect(item),
          child: Container(
            width: horizontal ? null : (width - 24) * unit,
            // never smaller than a finger: 44 points
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.center,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 9 * unit),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (item == MenuItem.road)
                    RoadIcon(color: color, size: 46 * unit)
                  else
                    Icon(menuItemIcon(item), color: color, size: 46 * unit),
                  SizedBox(height: 6 * unit),
                  // a narrow tab shrinks a long name rather than cutting it
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      menuItemLabel(item),
                      style: TextStyle(color: color, fontSize: phone ? 11 : 20 * unit, fontWeight: FontWeight.w600, height: 1.0),
                    ),
                  ),
                  if (badge != null) ...[
                    SizedBox(height: 4 * unit),
                    _badge(badge),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(RecordBadge badge) {
    TextStyle style(Color c, double size, FontWeight w) =>
        TextStyle(color: c, fontSize: _text(size), fontWeight: w, height: 1.0, fontFeatures: const [FontFeature.tabularFigures()]);
    final lines = switch (badge) {
      BufferBadge(:final length) => <Widget>[
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 9 * unit,
              height: 9 * unit,
              decoration: const BoxDecoration(color: _noteColor, shape: BoxShape.circle),
            ),
            SizedBox(width: 5 * unit),
            Text('last ${formatRecordingTime(length)}', style: style(_noteColor, 17, FontWeight.bold)),
          ]),
        ],
      RecordingBadge(:final length, :final cap, :final paused) => <Widget>[
          Text(formatRecordingTime(length), key: const ValueKey('recordTime'), style: style(_recordColor, 21, FontWeight.w800)),
          SizedBox(height: 3 * unit),
          if (paused)
            Row(key: const ValueKey('recordPaused'), mainAxisSize: MainAxisSize.min, children: [
              // the pause sign, drawn: two bars
              for (final gap in [3.0, 0.0]) ...[
                Container(
                  width: 4 * unit,
                  height: 13 * unit,
                  decoration: BoxDecoration(color: _pausedColor, borderRadius: BorderRadius.circular(1 * unit)),
                ),
                SizedBox(width: gap * unit),
              ],
              SizedBox(width: 5 * unit),
              Text('paused', style: style(_pausedColor, 15, FontWeight.w700)),
            ])
          else
            Text('of ${formatRecordingTime(cap)}', style: style(_noteColor, 15, FontWeight.w600)),
        ],
      SavedBadge(:final length) => <Widget>[
          Text('✓ Saved', key: const ValueKey('recordSaved'), style: style(_savedColor, 18, FontWeight.w800)),
          SizedBox(height: 3 * unit),
          Text('${formatRecordingTime(length)} clip', style: style(_noteColor, 15, FontWeight.w600)),
        ],
    };
    return FittedBox(fit: BoxFit.scaleDown, child: Column(mainAxisSize: MainAxisSize.min, children: lines));
  }
}

/// "2:14", or "1:02:14" past an hour
String formatRecordingTime(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
}
