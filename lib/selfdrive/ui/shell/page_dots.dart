// Dots under swiped pages, as on the Rivian's own app: the page shown is a short pill in the app's green, the others
// small grey dots, close together. The group is one 44 pt tall target: a tap goes to the next page.

import 'package:flutter/material.dart';
import 'package:opview/selfdrive/ui/style/rv.dart';

class PageDots extends StatelessWidget {
  final int count, current;

  /// what each page is, for screen readers
  final List<String> labels;

  /// goes to a page: the next one for a tap on the dots, a dot's own for a screen reader
  final ValueChanged<int> onTap;

  const PageDots({super.key, required this.count, required this.current, required this.labels, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final k = Rv.scale(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap((current + 1) % count),
      child: SizedBox(
        key: const ValueKey('pageDots'),
        height: Rv.touch * k,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < count; i++) ...[
            if (i > 0) SizedBox(width: 6 * k),
            Semantics(
              button: true,
              selected: i == current,
              label: '${labels[i]}, page ${i + 1} of $count',
              onTap: () => onTap(i),
              child: AnimatedContainer(
                key: ValueKey('pageDot_$i'),
                duration: Rv.fast,
                curve: Rv.curve,
                width: (i == current ? Rv.s20 : 6) * k,
                height: 6 * k,
                decoration: BoxDecoration(color: i == current ? Rv.accent : Rv.dotOff, borderRadius: BorderRadius.circular(Rv.rPill)),
              ),
            ),
          ],
        ]),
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
