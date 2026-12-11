import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

class NautermTabStripScroll extends StatefulWidget {
  const NautermTabStripScroll({
    super.key,
    required this.builder,
    this.edgeFadeColor,
  });

  final Widget Function(ScrollController controller) builder;
  final Color? edgeFadeColor;

  @override
  State<NautermTabStripScroll> createState() => _NautermTabStripScrollState();
}

class _NautermTabStripScrollState extends State<NautermTabStripScroll> {
  final _controller = ScrollController();
  final _metrics = ValueNotifier<ScrollMetrics?>(null);

  @override
  void dispose() {
    _controller.dispose();
    _metrics.dispose();
    super.dispose();
  }

  void _scrollWithMouseWheel(PointerSignalEvent signal) {
    if (signal is! PointerScrollEvent ||
        signal.kind != PointerDeviceKind.mouse ||
        signal.scrollDelta.dx != 0 ||
        signal.scrollDelta.dy == 0 ||
        !_controller.hasClients) {
      return;
    }
    final position = _controller.position;
    if (!position.hasContentDimensions ||
        !position.physics.shouldAcceptUserOffset(position)) {
      return;
    }
    final delta = axisDirectionIsReversed(position.axisDirection)
        ? -signal.scrollDelta.dy
        : signal.scrollDelta.dy;
    final target = (position.pixels + delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (target == position.pixels) return;

    // Horizontal input and Shift+wheel are handled by the child scroll view
    // first. Resolve plain mouse-wheel input here if the strip can scroll.
    GestureBinding.instance.pointerSignalResolver.register(
      signal,
      (_) => position.pointerScroll(delta),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strip = widget.builder(_controller);
    final fadeColor = widget.edgeFadeColor;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: _scrollWithMouseWheel,
        child: fadeColor == null
            ? strip
            : NotificationListener<ScrollMetricsNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0) {
                    _metrics.value = notification.metrics;
                  }
                  return false;
                },
                child: CustomPaint(
                  key: const ValueKey('tab-strip-edge-fade'),
                  foregroundPainter: _TabStripEdgeFade(
                    _controller,
                    fadeColor,
                    repaint: Listenable.merge([_controller, _metrics]),
                  ),
                  child: strip,
                ),
              ),
      ),
    );
  }
}

class _TabStripEdgeFade extends CustomPainter {
  _TabStripEdgeFade(this.controller, this.color, {required super.repaint});

  final ScrollController controller;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (!controller.hasClients ||
        !controller.position.hasContentDimensions ||
        size.isEmpty) {
      return;
    }
    final position = controller.position;
    final reversed = axisDirectionIsReversed(position.axisDirection);
    final width = math.min(16.0, size.width / 2);

    void draw(
      double remaining,
      Rect rect,
      Alignment outside,
      Alignment inside,
    ) {
      if (remaining <= 0) return;
      final gradient = LinearGradient(
        begin: outside,
        end: inside,
        colors: [
          color.withValues(
            alpha: color.a * (remaining / width).clamp(0.0, 1.0),
          ),
          color.withValues(alpha: 0),
        ],
      );
      canvas.drawRect(rect, Paint()..shader = gradient.createShader(rect));
    }

    draw(
      reversed ? position.extentAfter : position.extentBefore,
      Rect.fromLTWH(0, 0, width, size.height),
      Alignment.centerLeft,
      Alignment.centerRight,
    );
    draw(
      reversed ? position.extentBefore : position.extentAfter,
      Rect.fromLTWH(size.width - width, 0, width, size.height),
      Alignment.centerRight,
      Alignment.centerLeft,
    );
  }

  @override
  bool shouldRepaint(_TabStripEdgeFade oldDelegate) =>
      controller != oldDelegate.controller || color != oldDelegate.color;
}
