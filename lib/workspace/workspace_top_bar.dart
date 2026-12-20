// ignore_for_file: invalid_use_of_internal_member, implementation_imports

part of 'nauterm_workspace.dart';

const _topBarColorTransitionDuration = Duration(milliseconds: 180);
const _topBarColorTransitionCurve = Curves.easeOutCubic;
const _topBarTabSizeTransitionDuration = Duration(milliseconds: 280);
const _topBarTabSizeTransitionCurve = Curves.easeOutExpo;
const _topBarUpdateTransitionDuration = Duration(milliseconds: 180);
const double _topBarWorkspaceTabMaxWidth = 160;
const double _topBarWorkspaceTabChromeWidth = 39;
const double _topBarCollapsibleTabChromeWidth = 8 * 2 + 14 + 7;
const double _topBarIconButtonWidth = 34;
const double _topBarActionButtonSize = 30;
const double _topBarActionIconSize = 18;
const double _topBarUpdateProgressSize = 24;
const double _topBarDownloadingIconSize = 12;
const double _topBarControlGap = 10;
const double _topBarOverlayFadeWidth = 24;

Duration _topBarMotionDuration(BuildContext context, Duration duration) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.selectedTab,
    required this.currentWorkspace,
    required this.terminalTabs,
    required this.selectedTerminalId,
    required this.selectedTerminalViewId,
    required this.workspacePageActive,
    required this.workspacePageEnabled,
    required this.sftpTabEnabled,
    required this.terminalTheme,
    required this.terminalChrome,
    required this.connectionPageChrome,
    required this.onTabSelected,
    required this.onTerminalTabSelected,
    required this.onTerminalTabClosed,
    required this.onWorkspaceSelected,
    required this.onQuickConnect,
    this.updateNotice,
    required this.onUpdateDetails,
    required this.aiConversation,
    required this.aiToolbarAnchor,
    required this.aiAssistantAvailable,
    required this.aiAssistantOpen,
    required this.onAiAssistant,
    required this.terminalToolsAvailable,
    required this.terminalToolsOpen,
    required this.onTerminalTools,
    this.onStartWindowDrag,
    this.onToggleWindowMaximized,
    this.isFullscreen = false,
  });

  final _WorkspaceTab selectedTab;
  final _WorkspaceRuntimeState currentWorkspace;
  final List<_TerminalTab> terminalTabs;
  final int? selectedTerminalId;
  final int? selectedTerminalViewId;
  final bool workspacePageActive;
  final bool workspacePageEnabled;
  final bool sftpTabEnabled;
  final TerminalTheme terminalTheme;
  final bool terminalChrome;
  final bool connectionPageChrome;
  final ValueChanged<_WorkspaceTab> onTabSelected;
  final ValueChanged<int> onTerminalTabSelected;
  final ValueChanged<int> onTerminalTabClosed;
  final VoidCallback onWorkspaceSelected;
  final VoidCallback onQuickConnect;
  final StartupUpdateNotice? updateNotice;
  final VoidCallback onUpdateDetails;
  final AiConversationController aiConversation;
  final GlobalKey aiToolbarAnchor;
  final bool aiAssistantAvailable;
  final bool aiAssistantOpen;
  final VoidCallback onAiAssistant;
  final bool terminalToolsAvailable;
  final bool terminalToolsOpen;
  final VoidCallback onTerminalTools;
  final VoidCallback? onStartWindowDrag;
  final VoidCallback? onToggleWindowMaximized;
  final bool isFullscreen;

  @override
  Widget build(BuildContext context) {
    final isMacOS = defaultTargetPlatform == TargetPlatform.macOS;
    final isLinux = defaultTargetPlatform == TargetPlatform.linux;
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final usesCustomWindowControls = isLinux || isWindows;
    final background = connectionPageChrome
        ? _surface
        : terminalChrome
        ? terminalTheme.primary.background
        : _topBar;
    final foreground = connectionPageChrome
        ? _text
        : terminalChrome
        ? terminalTheme.primary.foreground
        : _topBarForeground;
    final actionHover = connectionPageChrome
        ? _blend(background, foreground, 0.09)
        : terminalChrome
        ? _blend(background, foreground, 0.13)
        : _topBarTabActive;
    final workspaceTabWidth = math.min(
      _topBarWorkspaceTabMaxWidth,
      _topBarWorkspaceTabNaturalWidth(context, currentWorkspace.name),
    );
    final rightControlAreaWidth =
        (updateNotice != null ? _topBarIconButtonWidth : 0) +
        (aiAssistantAvailable ? _topBarIconButtonWidth : 0) +
        (terminalToolsAvailable ? _topBarIconButtonWidth : 0) +
        (usesCustomWindowControls
            ? _topBarControlGap + _linuxWindowControlsWidth
            : _topBarControlGap);
    final rightOverlayWidth = rightControlAreaWidth + _topBarOverlayFadeWidth;
    final rightOverlayFadeStop = _topBarOverlayFadeWidth / rightOverlayWidth;

    return AnimatedContainer(
      duration: _topBarMotionDuration(context, _topBarColorTransitionDuration),
      curve: _topBarColorTransitionCurve,
      height: _topBarHeight,
      decoration: BoxDecoration(color: background),
      child: Stack(
        children: [
          Positioned.fill(
            child: _WindowDragHandle(
              onStartWindowDrag: isFullscreen ? null : onStartWindowDrag,
              onDoubleTap: isFullscreen ? null : onToggleWindowMaximized,
            ),
          ),
          Positioned.fill(
            child: Row(
              children: [
                SizedBox(
                  width: isMacOS
                      ? (isFullscreen ? 14 : _macTrafficLightInset)
                      : 8,
                ),
                _WorkspaceTabButton(
                  key: const ValueKey('workspace-top-tab:vaults'),
                  label: _WorkspaceTab.vaults.label,
                  icon: _WorkspaceTab.vaults.icon,
                  selected: selectedTab == _WorkspaceTab.vaults,
                  terminalChrome: terminalChrome,
                  connectionPageChrome: connectionPageChrome,
                  terminalTheme: terminalTheme,
                  onTap: () => onTabSelected(_WorkspaceTab.vaults),
                  collapseToIconWhenInactive: true,
                  constrainWidth: false,
                ),
                if (sftpTabEnabled) ...[
                  SizedBox(width: 6),
                  _WorkspaceTabButton(
                    key: const ValueKey('workspace-top-tab:sftp'),
                    label: _WorkspaceTab.sftp.label,
                    icon: _WorkspaceTab.sftp.icon,
                    selected: selectedTab == _WorkspaceTab.sftp,
                    terminalChrome: terminalChrome,
                    connectionPageChrome: connectionPageChrome,
                    terminalTheme: terminalTheme,
                    onTap: () => onTabSelected(_WorkspaceTab.sftp),
                    collapseToIconWhenInactive: true,
                    constrainWidth: false,
                  ),
                ],
                if (workspacePageEnabled) ...[
                  SizedBox(width: 6),
                  SizedBox(
                    width: workspaceTabWidth,
                    child: _WorkspaceTabButton(
                      key: const ValueKey('workspace-top-tab:workspace'),
                      label: currentWorkspace.name,
                      icon: currentWorkspace.icon,
                      selected:
                          selectedTab == _WorkspaceTab.sessions &&
                          workspacePageActive,
                      terminalChrome: terminalChrome,
                      connectionPageChrome: connectionPageChrome,
                      terminalTheme: terminalTheme,
                      onTap: onWorkspaceSelected,
                      constrainWidth: false,
                    ),
                  ),
                ],
                if (terminalTabs.isNotEmpty) const SizedBox(width: 6),
                Expanded(
                  child: SizedBox(
                    height: _topBarHeight,
                    child: NautermTabStripScroll(
                      key: const ValueKey('workspace-top-tab-strip'),
                      builder: (controller) => SingleChildScrollView(
                        controller: controller,
                        scrollDirection: Axis.horizontal,
                        hitTestBehavior: HitTestBehavior.deferToChild,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final (index, terminalTab)
                                in terminalTabs.indexed) ...[
                              if (index > 0) const SizedBox(width: 6),
                              _WorkspaceTabButton(
                                key: ValueKey(
                                  'terminal-top-tab:${terminalTab.id}',
                                ),
                                label: terminalTab.displayTitle(
                                  selectedViewId:
                                      selectedTerminalId == terminalTab.id
                                      ? selectedTerminalViewId
                                      : null,
                                ),
                                icon: LucideIcons.squareTerminal,
                                selected:
                                    selectedTab == _WorkspaceTab.sessions &&
                                    !workspacePageActive &&
                                    selectedTerminalId == terminalTab.id,
                                terminalChrome: terminalChrome,
                                connectionPageChrome: connectionPageChrome,
                                terminalTheme: terminalTheme,
                                onTap: () =>
                                    onTerminalTabSelected(terminalTab.id),
                                onClose: () =>
                                    onTerminalTabClosed(terminalTab.id),
                                showBellIndicator:
                                    terminalBellConfig.tabIndicator &&
                                    terminalTab.bellIndicator &&
                                    !(selectedTab == _WorkspaceTab.sessions &&
                                        !workspacePageActive &&
                                        selectedTerminalId == terminalTab.id),
                              ),
                            ],
                            _TopBarIconButton(
                              tooltip: tr(
                                'common.label.quickConnect',
                                fallback: 'Quick Connect',
                              ),
                              onPressed: onQuickConnect,
                              icon: Icons.add_rounded,
                              color: foreground,
                              background: background,
                            ),
                            SizedBox(width: rightOverlayWidth),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: rightOverlayWidth,
            child: IgnorePointer(
              child: AnimatedContainer(
                key: const ValueKey('topbar-right-fade'),
                duration: _topBarMotionDuration(
                  context,
                  _topBarColorTransitionDuration,
                ),
                curve: _topBarColorTransitionCurve,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      background.withValues(alpha: 0),
                      background,
                      background,
                    ],
                    stops: [0, rightOverlayFadeStop, 1],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            bottom: 0,
            width: rightControlAreaWidth,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _WindowDragHandle(
                    onStartWindowDrag: isFullscreen ? null : onStartWindowDrag,
                    onDoubleTap: isFullscreen ? null : onToggleWindowMaximized,
                  ),
                ),
                Positioned.fill(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (updateNotice case final notice?)
                        _TopBarIconButton(
                          key: const ValueKey('workspace-update-button'),
                          tooltip: context.tr(
                            notice.phase.statusKey,
                            args: {'version': notice.version},
                          ),
                          icon: notice.phase.icon,
                          color:
                              notice.canRestartToUpdate &&
                                  notice.phase !=
                                      StartupUpdatePhase.installFailed
                              ? _green
                              : foreground,
                          background: background,
                          hoverBackground: actionHover,
                          onPressed: onUpdateDetails,
                          showProgress: notice.phase.transferring,
                          progress: switch (notice.phase) {
                            StartupUpdatePhase.preparing => 0,
                            StartupUpdatePhase.verifying => 1,
                            _ => notice.progress,
                          },
                        ),
                      if (aiAssistantAvailable)
                        _AiActivityIndicator(
                          key: aiToolbarAnchor,
                          chat: aiConversation,
                          open: aiAssistantOpen,
                          child: _TopBarIconButton(
                            tooltip: context.tr(
                              aiAssistantOpen
                                  ? 'terminal.action.hideAiAssistant'
                                  : 'terminal.action.showAiAssistant',
                            ),
                            onPressed: onAiAssistant,
                            icon: LucideIcons.sparkles,
                            color: aiAssistantOpen
                                ? terminalTheme.primary.accent
                                : foreground,
                            background: background,
                            hoverBackground: actionHover,
                          ),
                        ),
                      if (terminalToolsAvailable)
                        _TopBarIconButton(
                          tooltip: context.tr(
                            terminalToolsOpen
                                ? 'terminal.action.hideTools'
                                : 'terminal.action.showTools',
                          ),
                          onPressed: onTerminalTools,
                          icon: LucideIcons.panelRight,
                          color: terminalToolsOpen
                              ? terminalTheme.primary.accent
                              : foreground,
                          background: background,
                          hoverBackground: actionHover,
                        ),
                      if (usesCustomWindowControls) ...[
                        SizedBox(width: _topBarControlGap),
                        _TopBarInteractiveRegion(
                          child: _LinuxWindowControls(foreground: foreground),
                        ),
                      ] else
                        SizedBox(width: _topBarControlGap),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

double _topBarWorkspaceTabNaturalWidth(
  BuildContext context,
  String label, {
  double chromeWidth = _topBarWorkspaceTabChromeWidth,
}) {
  final textPainter = TextPainter(
    text: TextSpan(
      text: label,
      style: TextStyle(
        fontSize: NautermFontSizes.labelLarge,
        fontWeight: NautermFontWeights.medium,
        letterSpacing: 0,
      ),
    ),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = chromeWidth + textPainter.width;
  textPainter.dispose();
  return width;
}

class _LinuxWindowControls extends StatelessWidget {
  const _LinuxWindowControls({required this.foreground});

  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final isWindows = defaultTargetPlatform == TargetPlatform.windows;
    final regularWindowController = switch (WindowScope.maybeOf(context)) {
      final WindowController controller => controller,
      _ => null,
    };

    Widget maximizeButtonArea(Widget button) {
      if (!isWindows || regularWindowController == null) return button;
      return MaximizeButtonArea(
        window: regularWindowController.nativeWindow,
        child: button,
      );
    }

    Widget buildControls(bool isMaximized) {
      return SizedBox(
        width: _linuxWindowControlsWidth,
        height: _topBarHeight,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(
            end: _linuxWindowControlsEndPadding,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _LinuxWindowControlButton(
                tooltip: tr('common.label.minimize', fallback: 'Minimize'),
                icon: Icon(LucideIcons.minus, size: 15),
                foreground: foreground,
                onPressed: regularWindowController == null
                    ? null
                    : () => regularWindowController.setMinimized(true),
              ),
              maximizeButtonArea(
                _LinuxWindowControlButton(
                  tooltip: isMaximized
                      ? tr('common.action.restore', fallback: 'Restore')
                      : tr('common.action.maximize', fallback: 'Maximize'),
                  icon: isMaximized
                      ? SvgPicture.asset(
                          'assets/icons/ui/window-restore.svg',
                          key: const ValueKey('window-restore-icon'),
                          width: 15,
                          height: 15,
                          colorFilter: ColorFilter.mode(
                            foreground,
                            BlendMode.srcIn,
                          ),
                        )
                      : const Icon(
                          LucideIcons.square,
                          key: ValueKey('window-maximize-icon'),
                          size: 13,
                        ),
                  foreground: foreground,
                  onPressed: regularWindowController == null
                      ? null
                      : () {
                          regularWindowController.setMaximized(!isMaximized);
                          if (isWindows) {
                            hideMainWindowTitleBar();
                          }
                        },
                ),
              ),
              _LinuxWindowControlButton(
                tooltip: tr('common.action.close', fallback: 'Close'),
                icon: Icon(LucideIcons.x, size: 15),
                foreground: foreground,
                hoverColor: _topBarDestructiveHover,
                onPressed: () {
                  if (!requestMainWindowClose()) {
                    regularWindowController?.destroy();
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    if (regularWindowController == null) {
      return buildControls(false);
    }
    return ListenableBuilder(
      listenable: regularWindowController,
      builder: (context, child) =>
          buildControls(regularWindowController.isMaximized),
    );
  }
}

class _LinuxWindowControlButton extends StatefulWidget {
  const _LinuxWindowControlButton({
    required this.tooltip,
    required this.icon,
    required this.foreground,
    this.hoverColor,
    this.onPressed,
  });

  final String tooltip;
  final Widget icon;
  final Color foreground;
  final Color? hoverColor;
  final VoidCallback? onPressed;

  @override
  State<_LinuxWindowControlButton> createState() =>
      _LinuxWindowControlButtonState();
}

class _LinuxWindowControlButtonState extends State<_LinuxWindowControlButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final hoverColor =
        widget.hoverColor ?? widget.foreground.withValues(alpha: 0.10);
    return SizedBox(
      width: _topBarIconButtonWidth,
      height: _topBarHeight,
      child: MouseRegion(
        cursor: widget.onPressed == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: Center(
            child: AnimatedContainer(
              duration: _topBarMotionDuration(
                context,
                const Duration(milliseconds: 120),
              ),
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: _hovered ? hoverColor : hoverColor.withValues(alpha: 0),
                borderRadius: BorderRadius.circular(7),
              ),
              child: IconTheme(
                data: IconThemeData(color: widget.foreground),
                child: Center(child: widget.icon),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBarInteractiveRegion extends StatefulWidget {
  const _TopBarInteractiveRegion({required this.child});

  final Widget child;

  @override
  State<_TopBarInteractiveRegion> createState() =>
      _TopBarInteractiveRegionState();
}

class _TopBarInteractiveRegionState extends State<_TopBarInteractiveRegion> {
  void _reportRegionAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final renderObject = context.findRenderObject();
      if (renderObject is! RenderBox || !renderObject.hasSize) {
        return;
      }
      updateMainWindowTitleBarInteractiveRegion(
        this,
        renderObject.localToGlobal(Offset.zero) & renderObject.size,
      );
    });
  }

  @override
  void dispose() {
    removeMainWindowTitleBarInteractiveRegion(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _reportRegionAfterLayout();
    return Listener(behavior: HitTestBehavior.opaque, child: widget.child);
  }
}

class _WindowDragHandle extends StatefulWidget {
  const _WindowDragHandle({this.onStartWindowDrag, this.onDoubleTap});

  final VoidCallback? onStartWindowDrag;
  final VoidCallback? onDoubleTap;

  @override
  State<_WindowDragHandle> createState() => _WindowDragHandleState();
}

class _WindowDragHandleState extends State<_WindowDragHandle> {
  DateTime? _lastPointerDownAt;
  Offset? _lastPointerDownPosition;

  void _handlePointerDown(PointerDownEvent event) {
    if (event.buttons != kPrimaryMouseButton) {
      return;
    }

    final now = DateTime.now();
    final lastPointerDownAt = _lastPointerDownAt;
    final lastPointerDownPosition = _lastPointerDownPosition;
    _lastPointerDownAt = now;
    _lastPointerDownPosition = event.position;

    if (widget.onDoubleTap != null &&
        lastPointerDownAt != null &&
        lastPointerDownPosition != null &&
        now.difference(lastPointerDownAt) <= kDoubleTapTimeout &&
        (event.position - lastPointerDownPosition).distance <= kDoubleTapSlop) {
      _lastPointerDownAt = null;
      _lastPointerDownPosition = null;
      widget.onDoubleTap!();
      return;
    }

    widget.onStartWindowDrag?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      // The right-side handle overlaps the full-width handle in the stack.
      behavior: HitTestBehavior.opaque,
      onPointerDown: widget.onStartWindowDrag == null
          ? null
          : _handlePointerDown,
      child: const SizedBox(height: _topBarHeight),
    );
  }
}

class _TopBarIconButton extends StatelessWidget {
  const _TopBarIconButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.background,
    required this.onPressed,
    this.hoverBackground,
    this.showProgress = false,
    this.progress,
  });

  final String tooltip;
  final IconData icon;
  final Color color;
  final Color background;
  final VoidCallback onPressed;
  final Color? hoverBackground;
  final bool showProgress;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final pressColor = color.withValues(alpha: 0.14);
    final style = switch (hoverBackground) {
      final hover? =>
        IconButton.styleFrom(
          fixedSize: const Size.square(_topBarActionButtonSize),
          animationDuration: _topBarMotionDuration(
            context,
            const Duration(milliseconds: 50),
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(7)),
          ),
          hoverColor: Colors.transparent,
          highlightColor: pressColor,
          focusColor: pressColor,
          splashFactory: MediaQuery.disableAnimationsOf(context)
              ? NoSplash.splashFactory
              : InkRipple.splashFactory,
        ).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered)
                ? hover
                : hover.withValues(alpha: 0),
          ),
        ),
      null => IconButton.styleFrom(
        hoverColor: _blend(background, color, 0.08),
        highlightColor: _blend(background, color, 0.16),
      ),
    };
    return _TopBarInteractiveRegion(
      child: SizedBox(
        width: _topBarIconButtonWidth,
        height: _topBarHeight,
        child: Center(
          child: IconButton(
            tooltip: tooltip,
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints.tightFor(
              width: _topBarActionButtonSize,
              height: _topBarActionButtonSize,
            ),
            padding: EdgeInsets.zero,
            onPressed: onPressed,
            style: style,
            icon: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: color),
              duration: _topBarMotionDuration(
                context,
                _topBarColorTransitionDuration,
              ),
              curve: _topBarColorTransitionCurve,
              builder: (context, animatedColor, child) {
                final currentColor = animatedColor ?? color;
                if (!showProgress) {
                  return Icon(
                    icon,
                    size: _topBarActionIconSize,
                    color: currentColor,
                  );
                }
                return TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: _topBarMotionDuration(
                    context,
                    _topBarUpdateTransitionDuration,
                  ),
                  curve: Curves.easeOutCubic,
                  builder: (context, amount, _) {
                    final alpha = currentColor.a * amount;
                    final iconSize =
                        _topBarActionIconSize +
                        (_topBarDownloadingIconSize - _topBarActionIconSize) *
                            amount;
                    return SizedBox.square(
                      dimension: _topBarUpdateProgressSize,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          Positioned.fill(
                            child: CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 2,
                              color: currentColor.withValues(alpha: alpha),
                              backgroundColor: currentColor.withValues(
                                alpha: alpha * 0.18,
                              ),
                            ),
                          ),
                          Icon(icon, size: iconSize, color: currentColor),
                        ],
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _WorkspaceTabButton extends StatefulWidget {
  const _WorkspaceTabButton({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.terminalChrome,
    required this.connectionPageChrome,
    required this.terminalTheme,
    required this.onTap,
    this.onClose,
    this.showBellIndicator = false,
    this.collapseToIconWhenInactive = false,
    this.constrainWidth = true,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool terminalChrome;
  final bool connectionPageChrome;
  final TerminalTheme terminalTheme;
  final VoidCallback onTap;
  final VoidCallback? onClose;
  final bool showBellIndicator;
  final bool collapseToIconWhenInactive;
  final bool constrainWidth;

  @override
  State<_WorkspaceTabButton> createState() => _WorkspaceTabButtonState();
}

class _WorkspaceTabButtonState extends State<_WorkspaceTabButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.connectionPageChrome
        ? (widget.selected ? _text : _mutedText)
        : widget.terminalChrome
        ? widget.terminalTheme.primary.foreground
        : widget.selected
        ? (_workspaceDark ? _text : const Color(0xffe9edf4))
        : (_workspaceDark ? _mutedText : const Color(0xffc6ccda));
    final baseBackground = widget.connectionPageChrome
        ? _blend(_surface, _text, widget.selected ? 0.09 : 0.035)
        : widget.terminalChrome
        ? _blend(
            widget.terminalTheme.primary.background,
            widget.terminalTheme.primary.foreground,
            widget.selected ? 0.13 : 0.06,
          )
        : widget.selected
        ? _topBarTabActive
        : (_workspaceDark
              ? _topBarTabInactive
              : const Color(0xff40465b).withValues(alpha: 0.72));

    final collapsed = widget.collapseToIconWhenInactive && !widget.selected;
    final expandedWidth = widget.constrainWidth
        ? widget.selected
              ? 220.0
              : 142.0
        : _topBarWorkspaceTabNaturalWidth(
            context,
            widget.label,
            chromeWidth: widget.collapseToIconWhenInactive
                ? _topBarCollapsibleTabChromeWidth
                : _topBarWorkspaceTabChromeWidth,
          );
    final width = collapsed ? 30.0 : expandedWidth;
    final colorDuration = _topBarMotionDuration(
      context,
      _topBarColorTransitionDuration,
    );
    final overlayAmount = _pressed ? 0.16 : (_hovered ? 0.08 : 0.0);
    final background = overlayAmount == 0
        ? baseBackground
        : _blend(baseBackground, color, overlayAmount);

    final button = AnimatedContainer(
      key: const ValueKey('top-tab-chrome'),
      duration: colorDuration,
      curve: _topBarColorTransitionCurve,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(7),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: color),
            duration: colorDuration,
            curve: _topBarColorTransitionCurve,
            builder: (context, animatedColor, child) {
              final foreground = animatedColor ?? color;
              final content = Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(widget.icon, size: 14),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      widget.label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: widget.collapseToIconWhenInactive
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                    ),
                  ),
                  if (widget.showBellIndicator) ...[
                    const SizedBox(width: 5),
                    const Icon(
                      LucideIcons.bell,
                      key: ValueKey('terminal-tab-bell-indicator'),
                      size: 12,
                    ),
                  ],
                  if (widget.onClose != null) ...[
                    const SizedBox(width: 5),
                    _TopBarTabCloseButton(
                      color: foreground,
                      onPressed: widget.onClose!,
                    ),
                  ],
                ],
              );
              return Padding(
                padding: EdgeInsets.only(
                  left: 8,
                  right: widget.onClose == null ? 8 : 6,
                ),
                child: IconTheme(
                  data: IconThemeData(color: foreground),
                  child: DefaultTextStyle(
                    style: TextStyle(
                      color: foreground,
                      fontSize: NautermFontSizes.labelLarge,
                      leadingDistribution: TextLeadingDistribution.even,
                      fontWeight: NautermFontWeights.medium,
                      letterSpacing: 0,
                    ),
                    child: widget.collapseToIconWhenInactive
                        ? ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              minWidth: expandedWidth - 16,
                              maxWidth: expandedWidth - 16,
                              child: content,
                            ),
                          )
                        : content,
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    final sizedButton = TweenAnimationBuilder<double>(
      tween: Tween<double>(end: width),
      duration: _topBarMotionDuration(
        context,
        _topBarTabSizeTransitionDuration,
      ),
      curve: _topBarTabSizeTransitionCurve,
      child: button,
      builder: (context, animatedWidth, child) =>
          SizedBox(width: animatedWidth, height: 30, child: child),
    );

    return _TopBarInteractiveRegion(
      child: SizedBox(
        height: _topBarHeight,
        child: Center(child: sizedButton),
      ),
    );
  }
}

class _TopBarTabCloseButton extends StatefulWidget {
  const _TopBarTabCloseButton({required this.color, required this.onPressed});

  final Color color;
  final VoidCallback onPressed;

  @override
  State<_TopBarTabCloseButton> createState() => _TopBarTabCloseButtonState();
}

class _TopBarTabCloseButtonState extends State<_TopBarTabCloseButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: _topBarMotionDuration(
            context,
            const Duration(milliseconds: 110),
          ),
          curve: Curves.easeOutCubic,
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: _pressed
                ? widget.color.withValues(alpha: 0.18)
                : _hovered
                ? widget.color.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Icon(
            Icons.close_rounded,
            size: 12,
            color: widget.color.withValues(
              alpha: _pressed || _hovered ? 0.95 : 0.72,
            ),
          ),
        ),
      ),
    );
  }
}
