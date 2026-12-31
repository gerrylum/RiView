// Dots over swiped pages, as on the Rivian's own app: the page shown is a short pill in the app's green, the others
// small grey dots, close together, in a dark pill floating over the page's bottom. It shows when the pages appear and
// while they are swiped, then slides away after a few seconds, so it takes no room. The pill is one 44 pt tall target:
// a tap goes to the next page.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';

/// a dot's size and the gap between dots, in points
const _dot = 6.0;

/// the pill's width for [count] pages, in points (times Rv.scale): its padding, the current page's dash, the other dots
/// and the gaps between them, its border
double pageDotsWidth(int count) => 2 * Rv.s16 + Rv.s20 + (count - 1) * 2 * _dot + 2;

/// how long the pill stays after the pages appear or stop moving
const pageDotsShowTime = Duration(seconds: 3);

class PageDots extends StatefulWidget {
  final int count, current;

  /// what each page is, for screen readers
  final List<String> labels;

  /// goes to a page: the next one for a tap on the dots, a dot's own for a screen reader
  final ValueChanged<int> onTap;

  /// the pages' controller: any swipe brings the pill back
  final Listenable? swiped;

  /// always shown: the pill has a slot of its own in the status bar (sideways), so it covers nothing
  final bool stay;

  const PageDots(
      {super.key, required this.count, required this.current, required this.labels, required this.onTap, this.swiped, this.stay = false});

  @override
  State<PageDots> createState() => _PageDotsState();
}

class _PageDotsState extends State<PageDots> {
  bool _shown = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    widget.swiped?.addListener(_show);
    _hide = Timer(pageDotsShowTime, _away);
  }

  @override
  void didUpdateWidget(PageDots old) {
    super.didUpdateWidget(old);
    if (old.swiped != widget.swiped) {
      old.swiped?.removeListener(_show);
      widget.swiped?.addListener(_show);
    }
    if (old.current != widget.current || old.stay != widget.stay) _show();
  }

  @override
  void dispose() {
    widget.swiped?.removeListener(_show);
    _hide?.cancel();
    super.dispose();
  }

  void _show() {
    _hide?.cancel();
    _hide = Timer(pageDotsShowTime, _away);
    if (!_shown && mounted) setState(() => _shown = true);
  }

  void _away() {
    if (mounted && !widget.stay) setState(() => _shown = false);
  }

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 280);
    final current = widget.current, count = widget.count;
    return IgnorePointer(
      // away, it takes no taps: the page under it has them
      ignoring: !_shown,
      child: AnimatedSlide(
        duration: time,
        curve: _shown ? Curves.easeOutBack : Curves.easeInCubic,
        offset: _shown ? Offset.zero : const Offset(0, 1.6),
        child: AnimatedOpacity(
          duration: time,
          curve: Curves.easeOut,
          opacity: _shown ? 1 : 0,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _show();
              widget.onTap((current + 1) % count);
            },
            child: Container(
              key: const ValueKey('pageDots'),
              height: Rv.touch * k,
              padding: EdgeInsets.symmetric(horizontal: Rv.s16 * k),
              decoration: BoxDecoration(
                color: const Color(0xE6141414),
                borderRadius: BorderRadius.circular(Rv.rPill),
                border: Border.all(color: Rv.line),
                boxShadow: [BoxShadow(color: Colors.black54, blurRadius: Rv.s16 * k, offset: Offset(0, Rv.s4 * k))],
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0) SizedBox(width: _dot * k),
                  Semantics(
                    button: true,
                    selected: i == current,
                    label: '${widget.labels[i]}, page ${i + 1} of $count',
                    onTap: () => widget.onTap(i),
                    child: AnimatedContainer(
                      key: ValueKey('pageDot_$i'),
                      duration: Rv.fast,
                      curve: Rv.curve,
                      width: (i == current ? Rv.s20 : _dot) * k,
                      height: _dot * k,
                      decoration: BoxDecoration(color: i == current ? Rv.accent : Rv.dotOff, borderRadius: BorderRadius.circular(Rv.rPill)),
                    ),
                  ),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// a swiped page kept while it is off screen: the camera's video does not restart
class KeepPage extends StatefulWidget {
  final Widget child;

  const KeepPage({super.key, required this.child});

  @override
  State<KeepPage> createState() => _KeepPageState();
}

class _KeepPageState extends State<KeepPage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
