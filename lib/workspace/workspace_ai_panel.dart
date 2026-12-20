part of 'nauterm_workspace.dart';

/// Stored separately from transcripts. Restoring geometry must never reopen a
/// chat, attach a terminal or grant a pending action.
class _AiPanelPlacement {
  bool floating = false;
  double right = 16, top = 16, width = 380, height = 540;

  static const _key = 'flutter_ai_panel';
  void load(NautermDataStore store) {
    try {
      final raw = store.getAppMetadata(_key);
      if (raw == null) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      double read(String key, double fallback) {
        final value = data[key];
        return value is num && value.isFinite ? value.toDouble() : fallback;
      }

      floating = data['floating'] == true;
      top = read('top', top);
      right = read('right', right);
      width = read('width', width);
      height = read('height', height);
    } on FormatException {
      // Invalid UI state should not prevent opening the workspace.
    } on NautermDataException {
      return;
    }
  }

  void save(NautermDataStore? store) {
    try {
      store?.setAppMetadata(
        _key,
        jsonEncode({
          'floating': floating,
          'right': right,
          'top': top,
          'width': width,
          'height': height,
        }),
      );
    } on NautermDataException {
      // The layout still works for the current session.
    }
  }

  Rect bounds(Size size) {
    final maxWidth = math.max(0.0, size.width - 16);
    final maxHeight = math.max(0.0, size.height - 16);
    final w = width.clamp(math.min(maxWidth, 320.0), maxWidth);
    final h = height.clamp(math.min(maxHeight, 350.0), maxHeight);
    final x = (size.width - right - w).clamp(
      8.0,
      math.max(8.0, size.width - w - 8),
    );
    final y = top.clamp(8.0, math.max(8.0, size.height - h - 8));
    return Rect.fromLTWH(
      x.toDouble(),
      y.toDouble(),
      w.toDouble(),
      h.toDouble(),
    );
  }

  void move(Size size, Offset delta) {
    final rect = bounds(size);
    right = (size.width - rect.right - delta.dx).clamp(
      8.0,
      math.max(8.0, size.width - rect.width - 8),
    );
    top = (rect.top + delta.dy).clamp(
      8.0,
      math.max(8.0, size.height - rect.height - 8),
    );
  }

  void resize(Size area, Rect start, Alignment corner, Offset delta) {
    final left = corner.x < 0;
    final upper = corner.y < 0;
    final maxWidth = (left ? start.right : area.width - start.left) - 8;
    final maxHeight = (upper ? start.bottom : area.height - start.top) - 8;
    width = (start.width + corner.x * delta.dx).clamp(
      math.min(320.0, start.width),
      math.max(start.width, maxWidth),
    );
    height = (start.height + corner.y * delta.dy).clamp(
      math.min(350.0, start.height),
      math.max(start.height, maxHeight),
    );
    right = area.width - (left ? start.right : start.left + width);
    top = upper ? start.bottom - height : start.top;
  }
}

/// Keep a single chat mounted while it moves between the dock and the floating
/// frame. Only the painted panel shrinks on minimize, never the chat layout.
class _AiPanelLayer extends StatefulWidget {
  const _AiPanelLayer({
    required super.key,
    required this.anchor,
    required this.open,
    required this.floating,
    required this.terminal,
    required this.toolsOpen,
    required this.dock,
    required this.bounds,
    required this.colors,
    required this.onResize,
    required this.onResizeEnd,
    required this.child,
  });

  final GlobalKey anchor;
  final bool open, floating, terminal, toolsOpen;
  final Rect dock, bounds;
  final _AiAssistantColors colors;
  final void Function(Rect start, Alignment corner, Offset delta) onResize;
  final VoidCallback onResizeEnd;
  final Widget child;

  @override
  State<_AiPanelLayer> createState() => _AiPanelLayerState();
}

class _AiPanelLayerState extends State<_AiPanelLayer>
    with TickerProviderStateMixin {
  static const _flightDuration = Duration(milliseconds: 260);
  static const _outset = 6.0;
  late final _visibility = AnimationController(
    vsync: this,
    value: widget.open ? 1 : 0,
  );
  late final _placement = AnimationController(
    vsync: this,
    value: widget.floating ? 1 : 0,
  );
  ({Rect bounds, Offset pointer})? _start;

  @override
  void didUpdateWidget(_AiPanelLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.floating != oldWidget.floating) {
      _placement.animateTo(
        widget.floating ? 1 : 0,
        duration: widget.open && oldWidget.open
            ? _workspacePanelTransitionDuration
            : Duration.zero,
      );
    }
    if (widget.open != oldWidget.open) {
      // Switching between docked tools replaces the content in place.
      final replace =
          !widget.floating && (widget.toolsOpen || oldWidget.toolsOpen);
      _visibility.animateTo(
        widget.open ? 1 : 0,
        duration: replace
            ? Duration.zero
            : widget.floating
            ? _flightDuration
            : _workspacePanelTransitionDuration,
      );
    }
  }

  @override
  void dispose() {
    _visibility.dispose();
    _placement.dispose();
    super.dispose();
  }

  void _endResize() {
    if (_start == null) return;
    _start = null;
    widget.onResizeEnd();
  }

  Offset _iconCenter() {
    final icon = widget.anchor.currentContext?.findRenderObject();
    final stage = context.findRenderObject();
    if (icon is RenderBox &&
        icon.hasSize &&
        stage is RenderBox &&
        stage.hasSize) {
      return stage.globalToLocal(
        icon.localToGlobal(icon.size.center(Offset.zero)),
      );
    }
    return widget.bounds.topRight;
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        AnimatedBuilder(
          animation: Listenable.merge([_visibility, _placement]),
          child: RepaintBoundary(child: widget.child),
          builder: (context, child) {
            final reveal = reduced
                ? (widget.open ? 1.0 : 0.0)
                : _workspacePanelTransitionCurve.transform(_visibility.value);
            if (!widget.open && reveal == 0) return const SizedBox.shrink();
            final floating = reduced
                ? (widget.floating ? 1.0 : 0.0)
                : _workspacePanelTransitionCurve.transform(_placement.value);
            final frame = Rect.lerp(widget.dock, widget.bounds, floating)!;
            final fly = widget.floating && reveal < 1;
            final scale = fly ? .04 + .96 * reveal : 1.0;
            final center = fly
                ? Offset.lerp(_iconCenter(), frame.center, reveal)! +
                      Offset(0, frame.height * .18 * reveal * (1 - reveal))
                : frame.center + Offset((1 - reveal) * frame.width, 0);
            return Positioned.fromRect(
              rect: Rect.fromCenter(
                center: center,
                width: frame.width,
                height: frame.height,
              ).inflate(_outset),
              child: IgnorePointer(
                ignoring:
                    !widget.open ||
                    reveal < 1 ||
                    (!reduced && _placement.isAnimating),
                child: Opacity(
                  opacity: fly ? math.min(1.0, reveal * 5) : 1,
                  child: Transform.scale(
                    scale: scale,
                    child: _frame(child!, floating),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _frame(Widget child, double floating) {
    final dark =
        ThemeData.estimateBrightnessForColor(widget.colors.background) ==
        Brightness.dark;
    final radius = BorderRadius.circular(12 * (widget.terminal ? 1 : floating));
    final inset = widget.terminal ? 1 - floating : 0.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.all(_outset),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!widget.floating)
                SizedBox.expand(
                  key: ValueKey(
                    widget.terminal
                        ? 'terminal-tools-region'
                        : 'ai-assistant-region',
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  4 * inset,
                  8 * inset,
                  8 * inset,
                  8 * inset,
                ),
                child: Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: floating * (dark ? .30 : .12),
                        ),
                        blurRadius: 14,
                        spreadRadius: -3,
                        offset: const Offset(0, 4),
                      ),
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: floating * (dark ? .16 : .06),
                        ),
                        blurRadius: 4,
                        spreadRadius: -1,
                        offset: const Offset(0, 1),
                      ),
                    ],
                  ),
                  foregroundDecoration: BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(
                      color: widget.colors.border.withValues(
                        alpha: floating * widget.colors.border.a,
                      ),
                    ),
                  ),
                  child: child,
                ),
              ),
            ],
          ),
        ),
        if (widget.floating)
          // Keep the grips outside the rounded clip and away from the controls.
          for (final (name, corner) in const [
            ('top-left', Alignment.topLeft),
            ('top-right', Alignment.topRight),
            ('bottom-left', Alignment.bottomLeft),
            ('bottom-right', Alignment.bottomRight),
          ])
            Align(
              alignment: corner,
              child: MouseRegion(
                key: ValueKey('ai-resize-$name'),
                cursor: cornerResizeCursor(corner),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  dragStartBehavior: DragStartBehavior.down,
                  onPanStart: (event) => _start = (
                    bounds: widget.bounds,
                    pointer: event.globalPosition,
                  ),
                  onPanUpdate: (event) {
                    final start = _start;
                    if (start == null) return;
                    widget.onResize(
                      start.bounds,
                      corner,
                      event.globalPosition - start.pointer,
                    );
                  },
                  onPanEnd: (_) => _endResize(),
                  onPanCancel: _endResize,
                  child: const SizedBox.square(dimension: 20),
                ),
              ),
            ),
      ],
    );
  }
}

class _AiActivityIndicator extends StatelessWidget {
  const _AiActivityIndicator({
    super.key,
    required this.chat,
    required this.open,
    required this.child,
  });
  final AiConversationController chat;
  final bool open;
  final Widget child;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: chat,
    child: child,
    builder: (context, child) {
      if (open) chat.markSeen();
      final running = chat.sending || chat.hasRunningTerminalCommand;
      return Stack(
        clipBehavior: Clip.none,
        children: [
          child!,
          if (!open &&
              (running ||
                  chat.hasUnseenReply ||
                  chat.hasUnresolvedTerminalCommands))
            Positioned(
              top: 2,
              right: 2,
              child: IgnorePointer(
                child: SizedBox.square(
                  dimension: 8,
                  child: running
                      ? const CircularProgressIndicator(strokeWidth: 1.5)
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _green,
                          ),
                        ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
