// RiView's look in one place: spacing, sizes, corners, type and colours, after Rivian's own app (dark, large rounded
// cards, pill and circle controls, bold titles over a quieter line). Every screen, a phone, a tablet or a head unit,
// takes its sizes from here, so the same thing is the same size everywhere.
//
// Values are points on a phone. A bigger screen (a head unit, a tablet) multiplies them by Rv.scale(context), 1 to 1.3:
// the shell sets it once (RvScale), so a card, a chip or a gap keeps its proportions from screen to screen.
//
// The driving view's overlays on the camera (speed, alerts, the path) keep the comma's own sizes: not from here.

import 'package:flutter/material.dart';

class Rv {
  Rv._();

  // -- spacing: a 4 pt grid; use these, never other numbers --
  static const double s2 = 2, s4 = 4, s8 = 8, s12 = 12, s16 = 16, s20 = 20, s24 = 24, s32 = 32, s40 = 40;

  /// a page's sides to its content, on every page (and Rv.gap from the top of the page); the shell adds none
  static const double edge = s16;

  /// between cards in a list or grid
  static const double gap = s12;

  /// inside a card, its edge to its content
  static const double cardPad = s16;

  // -- corners --
  // one base corner, 8, for every box: cards, tiles, the camera, Details, dialogs and sheets, and a box inside a card.
  // A card that holds boxes is rounder by its padding (around), so its curve runs parallel to theirs. Only chips,
  // buttons and the search field are pills
  static const double rBase = 8;
  static const double rCard = rBase;
  static const double rSheet = rBase; // a dialog's or sheet's corners
  static const double rControl = rBase; // a box inside a card

  /// the corner of a card or sheet that holds boxes, [pad] in from its edge
  static double around(double pad) => rControl + pad;
  static const double rPill = 999; // chips, buttons, search

  // -- sizes --
  static const double touch = 44; // the smallest tappable thing
  static const double circle = 52; // a round icon button (Rivian's lock / map buttons)
  static const double circleSmall = 44;
  static const double chip = 32; // a pill chip's height
  static const double field = 52; // search, a text field, a list button
  static const double tabBar = 64; // the floating tab bar's height
  static const double icon = 24;
  static const double logo = 56; // RiView's logo atop the menu column
  static const double rail = 76; // the menu column's width, sideways (room for an 11 pt "last 1:00")
  static const double statusBar = 60; // the status bar's height, sideways: a 44 pt target and s8 above and below
  static const double listRow = 64; // a row in a list of places or results
  /// the narrowest a card may be: a layout uses as many columns as fit cards this wide, and stacks below it
  static const double cardMin = 320;
  static const double iconSmall = 18;

  // -- colours --
  static const Color bg = Color(0xFF0E0F10); // behind everything (the bars, under the notch)
  static const Color card = Color(0xFF1C1D20); // a card
  static const Color raised = Color(0xFF2A2C30); // on a card: a button, a field, a selected segment
  static const Color circleFill = Color(0xFF34363A); // a round icon button
  static const Color line = Color(0x14FFFFFF); // dividers, a card's edge
  static const Color text = Colors.white;
  static const Color text2 = Color(0xFFB4B6BA); // a subtitle, a value's unit
  static const Color text3 = Color(0xFF8C8E92); // a caps label, a hint
  static const Color accent = Color(0xFF3ADB6D); // RiView's green: on, live, the current page
  static const Color orange = Color(0xFFFF9A3C); // a warning
  static const Color red = Color(0xFFFF5A5A); // a danger
  static const Color blue = Color(0xFF4D9DFF); // information, actual values
  static const Color dotOff = Color(0xFF5A5F66); // a page dot that isn't current

  // -- type (Roboto, as the app's theme) --
  static const TextStyle display = TextStyle(color: text, fontSize: 34, fontWeight: FontWeight.w700, height: 1.1, letterSpacing: -0.4);
  static const TextStyle title = TextStyle(color: text, fontSize: 22, fontWeight: FontWeight.w700, height: 1.2, letterSpacing: -0.2);
  static const TextStyle headline = TextStyle(color: text, fontSize: 17, fontWeight: FontWeight.w600, height: 1.25);
  static const TextStyle body = TextStyle(color: text, fontSize: 15, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle subtitle = TextStyle(color: text2, fontSize: 15, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle caption = TextStyle(color: text2, fontSize: 13, fontWeight: FontWeight.w400, height: 1.3);
  static const TextStyle label = TextStyle(color: text3, fontSize: 11, fontWeight: FontWeight.w700, height: 1.0, letterSpacing: 0.8);
  static const TextStyle figure =
      TextStyle(color: text, fontSize: 20, fontWeight: FontWeight.w600, height: 1.0, fontFeatures: [FontFeature.tabularFigures()]);
  static const TextStyle chipText = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, height: 1.0, letterSpacing: 0.4);

  // -- motion --
  static const Duration fast = Duration(milliseconds: 200);
  static const Curve curve = Curves.easeOutCubic;

  /// the size multiplier for this screen: 1 on a phone, more on a head unit or tablet (RvScale)
  static double scale(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RvScale>()?.scale ?? 1;

  /// a card's box
  /// a card's box; [r]: its corner (around(), for a card that holds boxes)
  static BoxDecoration cardBox([double k = 1, double r = rCard]) =>
      BoxDecoration(color: card, borderRadius: BorderRadius.circular(r * k), border: Border.all(color: line));
}

/// the shell's size multiplier for everything under it (Rv.scale), from the screen's size alone (a phone or not decides
/// behaviour, never size). Logical pixels are already about the same physical size everywhere, so a bigger screen only
/// gets a little more, for being seen from further away: 1 up to a 600 pt short side (phones, a 1024x600 head unit),
/// then in proportion to the screen, at most 1.3
class RvScale extends InheritedWidget {
  final double scale;

  const RvScale({super.key, required this.scale, required super.child});

  static double forScreen(Size size) => (size.shortestSide / 600).clamp(1.0, 1.3);

  @override
  bool updateShouldNotify(RvScale oldWidget) => scale != oldWidget.scale;
}
