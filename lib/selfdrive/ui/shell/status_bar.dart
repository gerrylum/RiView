// status bar along the bottom, under the camera: the clock and the comma's own figures
// (the block that sat in the Detailed layout's top right corner)
//
// every size is an Rv token times Rv.scale(context), the same bar on a phone, a tablet or a head unit

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/onroad/clock_renderer.dart';
import 'package:opview/selfdrive/ui/details/details_format.dart' show formatGear, networkBars;
import 'package:opview/selfdrive/ui/onroad/throttled.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';
import 'package:opview/selfdrive/ui/ui_state.dart';
import 'package:opview/services/app_settings.dart';


const _good = Rv.accent;
const _warn = Rv.orange;
const _noValue = '–';

/// Details on: a green wash behind a green label
const _onFill = Color(0x263ADB6D);

/// the figures in the bar, left to right, as (label, value, colour)
List<(String, String, Color)> statusBarFigures(UIState st) {
  final seen = st.deviceSeen;
  final calibrated = st.calStatus == 'calibrated';
  return [
    ('CPU', seen ? '${st.cpuTempC.round()}°C' : _noValue, Rv.text),
    ('MEM', seen ? '${st.memoryUsagePercent}%' : _noValue, Rv.text),
    ('DISK', seen ? '${(100 - st.freeSpacePercent).round()}%' : _noValue, Rv.text),
    // a comma four doesn't measure its own draw: the comma sends its supply instead, and nothing at all reads –
    ('POWER', seen && st.powerDrawW > 0 ? '${st.powerDrawW.toStringAsFixed(1)} W' : _noValue, Rv.text),
    ('CALIB', calibrated ? '100%' : (st.calPerc > 0 ? '${st.calPerc}%' : _noValue), calibrated ? _good : _warn),
    ('GEAR', formatGear(st.gearShifter), Rv.text),
  ];
}

/// the eight cells as (caps label, value), the clock first and Wi-Fi fifth: the bar's and the grid's
List<(String, Widget)> _cells(UIState st, ClockMode clockMode, double k) {
  final value = Rv.figure.copyWith(fontSize: Rv.figure.fontSize! * k);
  Widget figure((String, String, Color) f) => Text(f.$2, style: value.copyWith(color: f.$3));
  final figures = statusBarFigures(st);
  return [
    (
      'TIME',
      ClockText(
        key: const ValueKey('statusBarClock'),
        mode: clockMode,
        style: value,
        suffixStyle: Rv.label.copyWith(color: Rv.text2, fontWeight: FontWeight.w600, letterSpacing: 0, fontSize: Rv.label.fontSize! * k),
        suffixGap: Rv.s2 * k,
      )
    ),
    for (final f in figures.take(3)) (f.$1, figure(f)),
    ('WI-FI', _signal(networkBars(st.networkStrength), k)),
    for (final f in figures.skip(3)) (f.$1, figure(f)),
  ];
}

Widget _label(String text, double k) => Text(text, maxLines: 1, style: Rv.label.copyWith(fontSize: Rv.label.fontSize! * k));

/// the four signal bars
Widget _signal(int bars, double k) => Row(
      key: const ValueKey('statusBarWifi'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) SizedBox(width: Rv.s2 * k),
          Container(
            width: Rv.s4 * k,
            height: (Rv.s2 + (i + 1) * Rv.s4) * k,
            decoration: BoxDecoration(color: i < bars ? _good : Rv.dotOff, borderRadius: BorderRadius.circular(1 * k)),
          ),
        ],
      ],
    );

class StatusBar extends StatelessWidget {
  final UIState uiState;
  final ClockMode clockMode;

  /// the Details switch, first on the left where a driver's thumb finds it; null (off the Road
  /// screen): its spot is kept empty, so the figures and the bar's height don't move between pages
  final VoidCallback? onDetails;
  final bool detailsOn;
  final bool phone;

  const StatusBar({
    super.key,
    required this.uiState,
    required this.clockMode,
    this.onDetails,
    this.detailsOn = false,
    this.phone = false,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final k = Rv.scale(context);
        Widget divider() => Container(width: 1, height: Rv.chip * k, color: Rv.line);
        return Container(
          key: const ValueKey('statusBar'),
          height: Rv.statusBar * k,
          color: Rv.bg,
          // Rv.statusBar is a 44 pt Details button and s8 above and below
          padding: EdgeInsets.symmetric(horizontal: Rv.s8 * k, vertical: Rv.s8 * k),
          // the figures change a few times a second at most; no need to rebuild on every frame
          child: ThrottledByVersion(
            state: uiState,
            builder: (_) {
              final cells = _cells(uiState, clockMode, k);
              final details = onDetails;
              return Row(children: [
                Visibility(
                  visible: details != null,
                  maintainSize: true,
                  maintainAnimation: true,
                  maintainState: true,
                  child: DetailsButton(on: detailsOn, onTap: details ?? () {}, phone: phone),
                ),
                SizedBox(width: Rv.s12 * k),
                for (final (label, value) in cells) ...[
                  divider(),
                  Expanded(
                      child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: Rv.s4 * k),
                          // a last-resort guard (a long clock format); ~90 pt cells fit every figure at 11/20 pt
                          child: Center(
                              child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [_label(label, k), SizedBox(height: Rv.s4 * k), value],
                                  ))))),
                ],
              ]);
            },
          ),
        );
      });
}

/// Details on and off: first on the left of the comma's figures, which stay in view either way
class DetailsButton extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;
  final bool phone;

  const DetailsButton({super.key, required this.on, required this.onTap, this.phone = false});

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    final color = on ? _good : Rv.text;
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rCard * k));
    return Material(
      // a pill even when off: a quiet card fill; on, a green tint, with a green label
      color: on ? _onFill : Rv.card,
      shape: shape.copyWith(side: BorderSide(color: on ? _onFill : Rv.line)),
      child: InkWell(
        key: const ValueKey('statusDetails'),
        customBorder: shape,
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: Rv.touch * k),
          padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k),
          // as wide as its label: it sits on the left, not across the screen
          child: Align(widthFactor: 1, child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.insights, color: color, size: Rv.icon * k),
            SizedBox(width: Rv.s8 * k),
            Text('Details', style: Rv.headline.copyWith(color: color, fontSize: Rv.headline.fontSize! * k, height: 1.0)),
          ])),
        ),
      ),
    );
  }
}

/// the comma's figures as a 4 x 2 grid of tiles (a phone held upright): 11 pt labels over 20 pt values
class StatusGrid extends StatelessWidget {
  final UIState uiState;
  final ClockMode clockMode;

  /// a tile's height, as the shell keeps it (already × k): Rv.circle, or Rv.touch on a short phone
  final double tileHeight;

  const StatusGrid({super.key, required this.uiState, required this.clockMode, this.tileHeight = Rv.circle});

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    return ThrottledByVersion(
      key: const ValueKey('statusBar'),
      state: uiState,
      builder: (_) {
        final cells = _cells(uiState, clockMode, k);
        Widget tile((String, Widget) cell) => Expanded(
              child: Container(
                // two rows and an s8 gap: the height the shell keeps for the grid
                height: tileHeight,
                padding: EdgeInsets.symmetric(horizontal: Rv.s12 * k),
                decoration: BoxDecoration(
                    color: Rv.card, borderRadius: BorderRadius.circular(Rv.rCard * k), border: Border.all(color: Rv.line)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  _label(cell.$1, k),
                  SizedBox(height: (tileHeight < Rv.circle * k ? Rv.s2 : Rv.s8 - Rv.s2) * k),
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: cell.$2),
                ]),
              ),
            );
        Widget row(int from) => Row(children: [
              for (var i = from; i < from + 4; i++) ...[if (i > from) SizedBox(width: Rv.s8 * k), tile(cells[i])],
            ]);
        return Column(mainAxisSize: MainAxisSize.min, children: [row(0), SizedBox(height: Rv.s8 * k), row(4)]);
      },
    );
  }
}

/// Details on and off as a full-width row under the figures (a phone held upright): the
/// switch on the left where a thumb finds it, a chevron saying it opens below, green when on
class DetailsRow extends StatelessWidget {
  final bool on;
  final VoidCallback onTap;

  const DetailsRow({super.key, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    final color = on ? _good : Rv.text;
    return Material(
      color: on ? _onFill : Rv.card,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rCard * k), side: BorderSide(color: on ? _onFill : Rv.line)),
      child: InkWell(
        key: const ValueKey('statusDetails'),
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rv.rCard * k)),
        onTap: onTap,
        child: SizedBox(
          // Rv.touch, not Rv.field: the shell keeps Rv.touch * k for this row (app_shell's `below`)
          height: Rv.touch * k,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: Rv.s20 * k),
            child: Row(children: [
              Icon(Icons.insights, color: color, size: Rv.icon * k),
              SizedBox(width: Rv.s12 * k),
              Text('Details', style: Rv.headline.copyWith(color: color, fontSize: Rv.headline.fontSize! * k)),
              const Spacer(),
              Icon(on ? Icons.expand_less : Icons.expand_more, color: on ? _good : Rv.text3, size: Rv.icon * k),
            ]),
          ),
        ),
      ),
    );
  }
}
