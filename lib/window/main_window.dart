// ignore_for_file: invalid_use_of_internal_member, implementation_imports

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/src/widgets/_window.dart';
import 'package:flutter/src/widgets/_window_linux.dart';
import 'package:nativeapi_flutter/nativeapi_flutter.dart' show DisplayManager;
import 'package:nativeapi_flutter/windowing.dart';

import '../app/nauterm_app.dart';
import '../app/window_config.dart';
import '../terminal/terminal_config.dart';
import '../workspace/nauterm_workspace.dart';
import 'native_windowing.dart';
import 'file_drop_channel.dart';
import 'linux_window_chrome.dart';

class MainWindow extends StatefulWidget {
  const MainWindow({
    super.key,
    required this.workspaceController,
    required this.isContentMounted,
    required this.onWindowCloseRequested,
    required this.onWindowDestroyed,
  });

  final NautermWorkspaceController workspaceController;
  final bool isContentMounted;
  final Future<void> Function() onWindowCloseRequested;
  final VoidCallback onWindowDestroyed;

  @override
  State<MainWindow> createState() => _MainWindowState();
}

class _MainWindowState extends State<MainWindow> with WidgetsBindingObserver {
  Size get _resolvedWindowSize {
    final w = terminalWindowWidth;
    final h = terminalWindowHeight;
    if (w != null && h != null && w > 0 && h > 0) {
      return Size(
        w.clamp(mainWindowMinSize.width, double.infinity),
        h.clamp(mainWindowMinSize.height, double.infinity),
      );
    }
    return mainWindowSize;
  }

  late final WindowController _windowController = WindowController(
    size: _resolvedWindowSize,
    constraints: BoxConstraints(
      minWidth: mainWindowMinSize.width,
      minHeight: mainWindowMinSize.height,
    ),
    title: mainWindowTitle,
    delegate: _MainWindowDelegate(
      onCloseRequested: widget.onWindowCloseRequested,
      onDestroyed: widget.onWindowDestroyed,
    ),
  );

  @override
  void initState() {
    super.initState();
    if (_windowController case final WindowControllerLinux controller) {
      configureLinuxWindowChrome(controller.windowHandle);
    }
    final nativeWindow = _windowController.nativeWindow;
    if (nativeWindow != null) {
      initializeMainNativeWindow(
        nativeWindow,
        DisplayManager.instance.getPrimary(),
      );
    }
    if (!widget.workspaceController.dataDirectoryUnavailable) {
      NautermFileDropChannel.instance.attachWindow(nativeWindow);
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      hideMainWindowTitleBar();
    });
  }

  @override
  void dispose() {
    if (!widget.workspaceController.dataDirectoryUnavailable) {
      NautermFileDropChannel.instance.attachWindow(null);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    _reapplyTitleBarAfterSystemAppearanceChange();
  }

  void _reapplyTitleBarAfterSystemAppearanceChange() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      hideMainWindowTitleBar();
      unawaited(
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          if (mounted) {
            hideMainWindowTitleBar();
          }
        }),
      );
    });
  }

  void _startWindowDrag() {
    if (_windowController case final WindowControllerLinux controller) {
      unawaited(
        startLinuxWindowDrag(
          controller.windowHandle,
          controller.flutterViewHandle,
        ),
      );
      return;
    }
    startMainWindowDrag();
  }

  void _handleTitleBarDoubleClick() {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      _windowController.nativeWindow?.performTitleBarDoubleClick();
      return;
    }
    _windowController.setMaximized(!_windowController.isMaximized);
    hideMainWindowTitleBar();
  }

  @override
  Widget build(BuildContext context) {
    return Window(
      controller: _windowController,
      child: widget.isContentMounted
          ? NautermApp(
              onOpenSettings: showSettingsWindow,
              onOpenTerminalSettings: () =>
                  showSettingsWindow(page: NautermSettingsPage.terminal),
              workspaceController: widget.workspaceController,
              onStartWindowDrag: _startWindowDrag,
              onToggleWindowMaximized: _handleTitleBarDoubleClick,
            )
          : const SizedBox.shrink(),
    );
  }
}

class _MainWindowDelegate with WindowControllerDelegate {
  _MainWindowDelegate({
    required this.onCloseRequested,
    required this.onDestroyed,
  });

  final Future<void> Function() onCloseRequested;
  final VoidCallback onDestroyed;

  @override
  void onWindowCloseRequested(WindowController controller) {
    unawaited(onCloseRequested());
  }

  @override
  void onWindowDestroyed() {
    onDestroyed();
  }
}
