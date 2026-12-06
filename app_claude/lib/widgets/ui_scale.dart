import 'dart:math';

import 'package:flutter/material.dart';

// The layout NetGuard is designed for: a phone or a laptop window.
const Size designSize = Size(1280, 760);
const double maxUiScale = 2.0;

// How much to enlarge the UI on a big window (1.0 on phones and laptops).
// Both sides count, so a wide but short window is not blown up.
double uiScaleFor(Size window) {
  if (window.isEmpty) return 1.0;
  double scale = min(window.width / designSize.width, window.height / designSize.height);
  return scale.clamp(1.0, maxUiScale).toDouble();
}

// Enlarges the whole app evenly on large screens, like the browser's own zoom:
// the pages are laid out for a window of (real size / scale) and then drawn
// [scale] times bigger. Text stays sharp (it is drawn, not stretched as a picture)
// and taps land in the right place. On phones and laptops nothing changes.
class UiScale extends StatelessWidget {
  final Widget child;

  const UiScale({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    MediaQueryData media = MediaQuery.of(context);
    double scale = uiScaleFor(media.size);
    if (scale == 1.0) return child;

    Size logical = media.size / scale;
    return FittedBox(
      fit: BoxFit.fill,
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: logical.width,
        height: logical.height,
        child: MediaQuery(
          data: media.copyWith(
            size: logical,
            devicePixelRatio: media.devicePixelRatio * scale,
            padding: media.padding / scale,
            viewPadding: media.viewPadding / scale,
            viewInsets: media.viewInsets / scale,
          ),
          child: child,
        ),
      ),
    );
  }
}
