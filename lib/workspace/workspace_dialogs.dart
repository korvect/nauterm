part of 'nauterm_workspace.dart';

class _WorkspaceDialogThemeScope extends InheritedWidget {
  const _WorkspaceDialogThemeScope({
    required this.colors,
    required super.child,
  });

  final _AiAssistantColors colors;

  static _AiAssistantColors? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_WorkspaceDialogThemeScope>()
        ?.colors;
  }

  @override
  bool updateShouldNotify(_WorkspaceDialogThemeScope oldWidget) {
    return colors != oldWidget.colors;
  }
}

class _WorkspaceDialogFrame extends StatelessWidget {
  const _WorkspaceDialogFrame({
    required this.title,
    required this.content,
    required this.actions,
    this.width = 420,
    this.headerAccent,
  });

  static const double _contentMinHeight = 56;

  final Widget title;
  final Widget content;
  final List<Widget> actions;
  final double width;
  final Color? headerAccent;

  @override
  Widget build(BuildContext context) {
    final terminalColors = _WorkspaceDialogThemeScope.maybeOf(context);
    final surface = terminalColors?.background ?? _surface;
    final headerAccent = this.headerAccent;
    final header = headerAccent == null
        ? terminalColors?.inputBackground ?? _sidebar
        : Color.alphaBlend(headerAccent.withValues(alpha: 0.09), surface);
    final border = headerAccent == null
        ? terminalColors?.border ?? _sidebarDivider
        : Color.alphaBlend(headerAccent.withValues(alpha: 0.24), surface);
    final foreground = terminalColors?.foreground ?? _text;
    final dark = terminalColors == null
        ? _workspaceDark
        : terminalColors.canvasBackground.computeLuminance() < 0.45;
    return Dialog(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.38 : 0.14),
                blurRadius: 24,
                offset: const Offset(0, 14),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  key: const ValueKey('workspace-dialog-header'),
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                  decoration: BoxDecoration(
                    color: header,
                    border: Border(bottom: BorderSide(color: border)),
                  ),
                  child: DefaultTextStyle(
                    style: TextStyle(
                      color: headerAccent ?? foreground,
                      fontSize: NautermFontSizes.titleSmall,
                      fontWeight: NautermFontWeights.semibold,
                      letterSpacing: 0,
                    ),
                    child: title,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: _contentMinHeight,
                    ),
                    child: content,
                  ),
                ),
                if (actions.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: border)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        for (
                          var index = 0;
                          index < actions.length;
                          index++
                        ) ...[
                          if (index > 0) SizedBox(width: 8),
                          KeyedSubtree(
                            key: ValueKey('workspace-dialog-action:$index'),
                            child: actions[index],
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceConfirmDialog extends StatelessWidget {
  const _WorkspaceConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
    this.details,
    this.messageArgs = const {},
  });

  final Widget title;
  final String message;
  final String confirmLabel;
  final String? details;
  final Map<String, Object?> messageArgs;

  @override
  Widget build(BuildContext context) {
    final terminalColors = _WorkspaceDialogThemeScope.maybeOf(context);
    final messageStyle = TextStyle(
      color: terminalColors?.foreground ?? _text,
      fontSize: NautermFontSizes.labelLarge,
      fontWeight: NautermFontWeights.regular,
      height: 1.35,
      letterSpacing: 0,
    );
    return _WorkspaceDialogFrame(
      width: 380,
      title: title,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (details case final text?) ...[
            Text(
              text,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: messageStyle,
            ),
            const SizedBox(height: 10),
          ],
          Text(context.tr(message, args: messageArgs), style: messageStyle),
        ],
      ),
      actions: [
        _WorkspaceButton(
          label: 'common.action.cancel',
          variant: _WorkspaceButtonVariant.text,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        _WorkspaceButton(
          label: confirmLabel,
          type: _WorkspaceButtonType.error,
          variant: _WorkspaceButtonVariant.solid,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

class _WorkspaceRecoveryDecision {
  const _WorkspaceRecoveryDecision({
    required this.restore,
    this.alwaysRestore = false,
  });

  final bool restore;
  final bool alwaysRestore;
}

class _WorkspaceExitProgress extends StatelessWidget {
  const _WorkspaceExitProgress();

  @override
  Widget build(BuildContext context) => _WorkspaceDialogFrame(
    width: 360,
    title: Text(
      context.tr(
        'workspace.exit.waitingForBackgroundWork',
        fallback: 'Waiting for background work to finish…',
      ),
    ),
    content: const Padding(
      padding: EdgeInsets.all(12),
      child: Center(
        child: SizedBox.square(
          dimension: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    ),
    actions: const [],
  );
}

class _WorkspaceStartupErrorDialog extends StatefulWidget {
  const _WorkspaceStartupErrorDialog.localDataKey({required this.onRetry})
    : _dataDirectoryUnavailable = false;

  const _WorkspaceStartupErrorDialog.dataDirectoryUnavailable()
    : _dataDirectoryUnavailable = true,
      onRetry = null;

  final bool _dataDirectoryUnavailable;
  final Future<bool> Function()? onRetry;

  @override
  State<_WorkspaceStartupErrorDialog> createState() =>
      _WorkspaceStartupErrorDialogState();
}

class _WorkspaceStartupErrorDialogState
    extends State<_WorkspaceStartupErrorDialog> {
  bool _busy = false;
  bool _relaunchFailed = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    final ready = await widget.onRetry!();
    if (!mounted) return;
    if (ready) {
      Navigator.of(context).pop();
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _quit() async {
    setState(() => _busy = true);
    await quitFromStartupErrorDialog(
      hasDataDirectoryLock: !widget._dataDirectoryUnavailable,
    );
  }

  Future<void> _restart() async {
    setState(() {
      _busy = true;
      _relaunchFailed = false;
    });
    try {
      await scheduleNautermRelaunch();
    } on io.ProcessException catch (error, stackTrace) {
      NautermLog.error(
        'application',
        'Unable to launch the application restart helper.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _busy = false;
          _relaunchFailed = true;
        });
      }
      return;
    }
    await quitFromStartupErrorDialog(
      hasDataDirectoryLock: !widget._dataDirectoryUnavailable,
    );
  }

  @override
  Widget build(BuildContext context) {
    final canRetry = widget.onRetry != null;
    final title = widget._dataDirectoryUnavailable
        ? 'workspace.dataDirectoryUnavailable.title'
        : 'workspace.localDataKey.title';
    final description = widget._dataDirectoryUnavailable
        ? 'workspace.dataDirectoryUnavailable.description'
        : canRetry
        ? 'workspace.localDataKey.keychainDescription'
        : 'workspace.localDataKey.description';
    final danger = _workspaceDark
        ? const Color(0xffff8b8b)
        : const Color(0xffb91c1c);
    return _WorkspaceDialogFrame(
      headerAccent: danger,
      title: Row(
        children: [
          Icon(LucideIcons.circleAlert, color: danger, size: 18),
          const SizedBox(width: 8),
          Flexible(child: Text(context.tr(title))),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr(description)),
          if (_busy) ...[
            const SizedBox(height: 12),
            const SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
          if (_relaunchFailed) ...[
            const SizedBox(height: 8),
            Text(context.tr('workspace.localDataKey.relaunchFailed')),
          ],
        ],
      ),
      actions: [
        _WorkspaceButton(
          label: context.tr('common.action.quit'),
          onPressed: _busy ? null : _quit,
        ),
        _WorkspaceButton(
          label: context.tr('common.action.restart'),
          type: canRetry
              ? _WorkspaceButtonType.defaultType
              : _WorkspaceButtonType.primary,
          onPressed: _busy ? null : _restart,
        ),
        if (canRetry)
          _WorkspaceButton(
            label: context.tr('common.action.retry'),
            type: _WorkspaceButtonType.primary,
            onPressed: _busy ? null : _retry,
          ),
      ],
    );
  }
}

class _WorkspaceRecoveryDialog extends StatefulWidget {
  const _WorkspaceRecoveryDialog({
    required this.unexpectedExit,
    required this.hasSessions,
    required this.hasForwards,
  });

  final bool unexpectedExit;
  final bool hasSessions;
  final bool hasForwards;

  @override
  State<_WorkspaceRecoveryDialog> createState() =>
      _WorkspaceRecoveryDialogState();
}

class _WorkspaceRecoveryDialogState extends State<_WorkspaceRecoveryDialog> {
  bool _alwaysRestore = false;

  @override
  Widget build(BuildContext context) {
    return _WorkspaceDialogFrame(
      width: 430,
      title: Text(
        widget.unexpectedExit
            ? context.tr(
                'workspace.restore.unexpectedExit.title',
                fallback: '{appName} closed unexpectedly',
              )
            : context.tr(
                'workspace.restore.startup.title',
                fallback: 'Restore previous workspace?',
              ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(switch ((widget.hasSessions, widget.hasForwards)) {
              (true, true) =>
                'workspace.restore.sessionsAndForwards.description',
              (false, true) => 'workspace.restore.forwards.description',
              _ => 'workspace.restore.sessions.description',
            }),
            style: TextStyle(
              color: _text,
              fontSize: NautermFontSizes.labelLarge,
              fontWeight: NautermFontWeights.regular,
              height: 1.35,
              letterSpacing: 0,
            ),
          ),
          if (!widget.unexpectedExit) ...[
            const SizedBox(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(7),
              onTap: () => setState(() => _alwaysRestore = !_alwaysRestore),
              child: Row(
                children: [
                  Checkbox(
                    value: _alwaysRestore,
                    onChanged: (value) =>
                        setState(() => _alwaysRestore = value ?? false),
                    activeColor: _blue,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.tr(
                        'workspace.restore.dontAskAgain',
                        fallback: "Don't ask again",
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      actions: [
        _WorkspaceButton(
          label: context.tr(
            'workspace.restore.startFresh',
            fallback: 'Start Fresh',
          ),
          variant: _WorkspaceButtonVariant.text,
          onPressed: () =>
              Navigator.of(context)
                  .pop(const _WorkspaceRecoveryDecision(restore: false)),
        ),
        _WorkspaceButton(
          label: context.tr(
            'workspace.restore.restoreWorkspace',
            fallback: 'Restore Workspace',
          ),
          type: _WorkspaceButtonType.primary,
          variant: _WorkspaceButtonVariant.solid,
          onPressed: () => Navigator.of(context).pop(
            _WorkspaceRecoveryDecision(
              restore: true,
              alwaysRestore: _alwaysRestore,
            ),
          ),
        ),
      ],
    );
  }
}

class _WorkspacePageTransition extends StatelessWidget {
  const _WorkspacePageTransition({required this.pageKey, required this.child});

  final String pageKey;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSwitcher(
        duration: _workspacePageTransitionDuration,
        reverseDuration: _workspacePageTransitionDuration,
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (currentChild, previousChildren) {
          final terminalLayout =
              pageKey == 'sessions' || pageKey.startsWith('terminal:');
          return Stack(
            fit: StackFit.expand,
            // Do not keep an outgoing terminal preview mounted: it can share
            // the controller and overwrite the full terminal's viewport.
            children: [?currentChild, if (!terminalLayout) ...previousChildren],
          );
        },
        transitionBuilder: (child, animation) {
          final offset = Tween<Offset>(
            begin: const Offset(0, 0.018),
            end: Offset.zero,
          ).animate(animation);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: offset, child: child),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(pageKey),
          child: RepaintBoundary(child: child),
        ),
      ),
    );
  }
}

class _TerminalSplitPaneView extends StatefulWidget {
  const _TerminalSplitPaneView({
    super.key,
    required this.axis,
    required this.theme,
    required this.initialFractions,
    required this.onFractionsChanged,
    required this.children,
  });

  final Axis axis;
  final TerminalTheme theme;
  final List<double> initialFractions;
  final ValueChanged<List<double>> onFractionsChanged;
  final List<Widget> children;

  @override
  State<_TerminalSplitPaneView> createState() => _TerminalSplitPaneViewState();
}

class _TerminalSplitPaneViewState extends State<_TerminalSplitPaneView> {
  static const double _dividerExtent = 5;

  late List<double> _fractions = _validSplitFractions(
    widget.initialFractions,
    widget.children.length,
  );

  @override
  void didUpdateWidget(covariant _TerminalSplitPaneView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.children.length != widget.children.length ||
        oldWidget.axis != widget.axis) {
      _fractions = _equalFractions(widget.children.length);
    } else if (!listEquals(
          oldWidget.initialFractions,
          widget.initialFractions,
        ) &&
        !listEquals(_fractions, widget.initialFractions)) {
      _fractions = _validSplitFractions(
        widget.initialFractions,
        widget.children.length,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.children.length <= 1) {
      return widget.children.single;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final mainExtent = widget.axis == Axis.horizontal
            ? constraints.maxWidth
            : constraints.maxHeight;
        final usableExtent = math.max(
          0.0,
          mainExtent - _dividerExtent * (widget.children.length - 1),
        );

        final pieces = <Widget>[];
        for (var index = 0; index < widget.children.length; index++) {
          final paneExtent = usableExtent * _fractions[index];
          pieces.add(
            SizedBox(
              width: widget.axis == Axis.horizontal
                  ? paneExtent
                  : double.infinity,
              height: widget.axis == Axis.vertical
                  ? paneExtent
                  : double.infinity,
              child: widget.children[index],
            ),
          );

          if (index != widget.children.length - 1) {
            pieces.add(
              _TerminalSplitDivider(
                axis: widget.axis,
                theme: widget.theme,
                onDrag: (delta) => _adjustDivider(index, delta, usableExtent),
              ),
            );
          }
        }

        return widget.axis == Axis.vertical
            ? Column(children: pieces)
            : Row(children: pieces);
      },
    );
  }

  void _adjustDivider(int dividerIndex, double deltaPixels, double extent) {
    if (extent <= 0) {
      return;
    }

    final minFraction = math.min(0.18, 1 / (widget.children.length * 2));
    final deltaFraction = deltaPixels / extent;
    final left = _fractions[dividerIndex];
    final right = _fractions[dividerIndex + 1];
    final clampedDelta = deltaFraction.clamp(
      minFraction - left,
      right - minFraction,
    );
    if (clampedDelta == 0) {
      return;
    }

    setState(() {
      _fractions[dividerIndex] = left + clampedDelta;
      _fractions[dividerIndex + 1] = right - clampedDelta;
    });
    widget.onFractionsChanged(List<double>.unmodifiable(_fractions));
  }

  static List<double> _equalFractions(int count) {
    if (count <= 0) {
      return const [];
    }

    return List<double>.filled(count, 1 / count, growable: false);
  }
}

class _TerminalSplitDivider extends StatefulWidget {
  const _TerminalSplitDivider({
    required this.axis,
    required this.theme,
    required this.onDrag,
  });

  final Axis axis;
  final TerminalTheme theme;
  final ValueChanged<double> onDrag;

  @override
  State<_TerminalSplitDivider> createState() => _TerminalSplitDividerState();
}

class _TerminalSplitDividerState extends State<_TerminalSplitDivider> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final horizontal = widget.axis == Axis.horizontal;
    final cursor = horizontal
        ? SystemMouseCursors.resizeColumn
        : SystemMouseCursors.resizeRow;
    final background = widget.theme.primary.background;
    final foreground = widget.theme.primary.foreground;
    final accent = widget.theme.primary.accent;
    final baseLine = _blend(
      background,
      foreground,
      widget.theme.type == TerminalThemeType.dark ? 0.18 : 0.14,
    );
    final lineColor = _hovered ? _blend(baseLine, accent, 0.7) : baseLine;
    final railColor = _hovered
        ? _blend(
            background,
            accent,
            widget.theme.type == TerminalThemeType.dark ? 0.12 : 0.07,
          )
        : background;
    final lineExtent = math.max(
      0.5,
      1 / MediaQuery.devicePixelRatioOf(context),
    );

    return MouseRegion(
      cursor: cursor,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanUpdate: (details) {
          widget.onDrag(horizontal ? details.delta.dx : details.delta.dy);
        },
        child: Container(
          width: horizontal
              ? _TerminalSplitPaneViewState._dividerExtent
              : double.infinity,
          height: horizontal
              ? double.infinity
              : _TerminalSplitPaneViewState._dividerExtent,
          color: railColor,
          child: Center(
            child: Container(
              width: horizontal ? lineExtent : double.infinity,
              height: horizontal ? double.infinity : lineExtent,
              color: lineColor,
            ),
          ),
        ),
      ),
    );
  }
}
