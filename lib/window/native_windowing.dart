// ignore_for_file: invalid_use_of_internal_member, implementation_imports

import 'dart:async';
import 'dart:io' as io;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:nativeapi/nativeapi.dart' show Display;
import 'package:nativeapi_flutter/nativeapi_flutter.dart';

import '../app/window_config.dart';
import '../data/nauterm_config_store.dart';
import '../data/nauterm_paths.dart';
import '../terminal/terminal_config.dart';
import '../update/desktop_update.dart';

abstract interface class NautermRootController {
  void showMainWindow();

  Future<void> closeMainWindow();

  void showSettingsWindow();

  void closeSettingsWindow();

  void closeSelectedTerminalTab();

  Future<void> openQuickConnect();

  Future<void> openNewLocalTerminal();

  Future<bool> requestQuit();
}

bool _configured = false;
bool _dataDirectoryUnavailable = false;
bool _settingsWindowRequested = false;
NautermSettingsPage? _requestedSettingsPage;
final ValueNotifier<int> settingsPageRequestRevision = ValueNotifier<int>(0);
int? _mainWindowId;
NautermRootController? _rootController;
final Set<int> _positionedWindowIds = <int>{};
Timer? _windowGeometryPersistTimer;
bool _mainWindowMaximized = false;
Map<String, String>? _lastNativeMenuShortcuts;
const MethodChannel _appMenuChannel = MethodChannel(
  'com.korvect.nauterm/app_menu',
);
const MethodChannel _titleBarRegionsChannel = MethodChannel(
  'com.korvect.nauterm/title_bar_regions',
);
final Map<Object, Rect> _mainWindowTitleBarInteractiveRegions =
    <Object, Rect>{};
bool _mainWindowTitleBarRegionsUpdateScheduled = false;

enum NautermSettingsPage { terminal, ai, about }

NautermSettingsPage? takeRequestedSettingsPage() {
  final page = _requestedSettingsPage;
  _requestedSettingsPage = null;
  return page;
}

Future<void> waitForNautermUiPresentation() async {
  final binding = WidgetsBinding.instance;
  await binding.waitUntilFirstFrameRasterized;
  // Rasterization is reported just before the platform compositor presents the
  // texture. Give macOS one display turn before a Keychain sheet can block it.
  await Future<void>.delayed(const Duration(milliseconds: 120));
}

void registerNautermRoot(NautermRootController controller) {
  _rootController = controller;
}

void unregisterNautermRoot(NautermRootController controller) {
  if (identical(_rootController, controller)) {
    _rootController = null;
  }
}

void configureNativeWindowing({bool dataDirectoryUnavailable = false}) {
  if (_configured) {
    return;
  }
  _configured = true;
  _dataDirectoryUnavailable = dataDirectoryUnavailable;
  _appMenuChannel.setMethodCallHandler(_handleAppMenuMethodCall);
  syncNativeMenuShortcuts();

  final primaryDisplay = DisplayManager.instance.getPrimary();

  WindowManager.instance.addListener((event) {
    if (event is! WindowMaximizedEvent) return;
    if (event.windowId == _mainWindowId) {
      _mainWindowMaximized = true;
      hideMainWindowTitleBar();
    }
  });
  WindowManager.instance.addListener((event) {
    if (event is! WindowRestoredEvent) return;
    if (event.windowId == _mainWindowId) {
      _mainWindowMaximized = false;
      hideMainWindowTitleBar();
      _scheduleMainWindowGeometryPersist();
    }
  });
  WindowManager.instance.addListener((event) {
    if (event is! WindowMovedEvent) return;
    if (event.windowId != _mainWindowId || _mainWindowMaximized) {
      return;
    }
    _scheduleMainWindowGeometryPersist();
  });
  WindowManager.instance.addListener((event) {
    if (event is! WindowResizedEvent) return;
    if (event.windowId != _mainWindowId || _mainWindowMaximized) {
      return;
    }
    _scheduleMainWindowGeometryPersist();
  });
  WindowManager.instance.addListener((event) {
    if (event.windowId != _mainWindowId) return;
    switch (event) {
      case WindowEnteredFullScreenEvent():
        fullscreenNotifier.value = true;
      case WindowExitedFullScreenEvent():
        fullscreenNotifier.value = false;
        hideMainWindowTitleBar();
        _scheduleMainWindowGeometryPersist();
      default:
        break;
    }
  });

  WindowManager.instance.setWillShowHook((windowId) {
    final window = WindowManager.instance.get(windowId);
    if (window != null) {
      switch (window.title) {
        case mainWindowTitle:
          initializeMainNativeWindow(window, primaryDisplay);
          break;
        case settingsWindowTitle:
          initializeSettingsNativeWindow(window, primaryDisplay);
          if (!_settingsWindowRequested) return;
      }
    }
    WindowManager.instance.callOriginalShow(windowId);
  });
}

void syncNativeMenuShortcuts() {
  if (!io.Platform.isMacOS) return;
  final shortcuts = <String, String>{
    'quickConnect': terminalShortcutConfig.quickConnect,
    'newLocalTerminal': terminalShortcutConfig.newLocalTerminal,
    'openSettings': terminalShortcutConfig.openSettings,
    'closeTab': terminalShortcutConfig.closeTab,
  };
  if (mapEquals(shortcuts, _lastNativeMenuShortcuts)) return;
  _lastNativeMenuShortcuts = shortcuts;
  unawaited(
    _appMenuChannel
        .invokeMethod<void>('setMenuShortcuts', shortcuts)
        .catchError((Object _) {
          if (identical(shortcuts, _lastNativeMenuShortcuts)) {
            _lastNativeMenuShortcuts = null;
          }
        }),
  );
}

// Flutter can show a new native window before assigning its title. Call these
// after controller creation as well as from the show hook, which only recognizes
// titled windows. Restore geometry once, but reapply constraints on every show.
void initializeMainNativeWindow(Window window, Display? primaryDisplay) {
  _mainWindowId = window.id;
  _applyMainWindowChrome(window);
  window.minimumSize = mainWindowMinSize.toNative();
  if (primaryDisplay != null && _positionedWindowIds.add(window.id)) {
    _restoreMainWindowGeometry(window, primaryDisplay);
  }
}

void initializeSettingsNativeWindow(Window window, Display? primaryDisplay) {
  window.minimumSize = settingsWindowMinSize.toNative();
  if (primaryDisplay != null && _positionedWindowIds.add(window.id)) {
    _positionWindow(
      window,
      primaryDisplay,
      size: settingsWindowSize,
      minSize: settingsWindowMinSize,
    );
  }
}

Future<Object?> _handleAppMenuMethodCall(MethodCall call) async {
  switch (call.method) {
    case 'showSettings':
      showSettingsWindow();
      return null;
    case 'showAbout':
      showSettingsWindow(page: NautermSettingsPage.about);
      return null;
    case 'showMainWindow':
      showMainWindow();
      return null;
    case 'closeSelectedTerminalTab':
      _rootController?.closeSelectedTerminalTab();
      return null;
    case 'newConnection':
      await _rootController?.openQuickConnect();
      return null;
    case 'newLocalTerminal':
      await _rootController?.openNewLocalTerminal();
      return null;
    case 'requestQuit':
      final shouldQuit =
          await (_rootController?.requestQuit() ?? Future.value(true));
      if (shouldQuit) {
        captureMainWindowGeometry();
        await persistMainWindowGeometry();
      }
      return shouldQuit;
    default:
      throw MissingPluginException('Unknown app menu method: ${call.method}');
  }
}

void showMainWindow() {
  final rootController = _rootController;
  if (rootController != null) {
    rootController.showMainWindow();
  } else if (_dataDirectoryUnavailable) {
    requestMainWindowFocus();
  }
}

bool requestMainWindowClose() {
  final rootController = _rootController;
  if (rootController == null) {
    return _dataDirectoryUnavailable;
  }

  unawaited(rootController.closeMainWindow());
  return true;
}

void showSettingsWindow({NautermSettingsPage? page}) {
  _requestedSettingsPage = page;
  if (page != null) {
    settingsPageRequestRevision.value++;
  }
  _rootController?.showSettingsWindow();
}

void requestSettingsWindowFocus() {
  for (final window in _allWindows()) {
    if (window.title == settingsWindowTitle) {
      window.show();
      window.focus();
      return;
    }
  }
}

void hideSettingsNativeWindow() {
  for (final window in _allWindows()) {
    if (window.title == settingsWindowTitle) {
      window.hide();
    }
  }
}

void requestMainWindowFocus() {
  withMainWindow((window) {
    window.show();
    if (window.isMinimized) {
      window.restore();
    }
    window.focus();
    _centerTrafficLights(window);
  });
}

void hideMainWindow() {
  final window = _mainWindow();
  if (window == null) {
    return;
  }
  window.hide();
  if (_isNormalWindow(window)) {
    _applyMainWindowBounds(window.bounds.toRect());
    _scheduleMainWindowGeometryPersist();
  }
}

Future<void> quitNautermApplication({int exitCode = 0}) async {
  captureMainWindowGeometry();
  await persistMainWindowGeometry();

  if (defaultTargetPlatform == TargetPlatform.macOS) {
    return;
  }

  hideMainWindow();
  await Future<void>.delayed(Duration.zero);
  io.exit(exitCode);
}

Future<void> scheduleNautermRelaunch() async {
  final executable = io.Platform.isLinux
      ? io.Platform.environment['APPIMAGE'] ?? io.Platform.resolvedExecutable
      : io.Platform.resolvedExecutable;
  if (!io.Platform.isWindows) {
    await launchUnixExecutableAfterQuit(executable);
    return;
  }

  final windowsDirectory =
      io.Platform.environment['SystemRoot'] ?? r'C:\Windows';
  await io.Process.start(
    '$windowsDirectory\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-WindowStyle',
      'Hidden',
      '-Command',
      'Wait-Process -Id ${io.pid} -ErrorAction SilentlyContinue; '
          r'Start-Process -FilePath $env:NAUTERM_RESTART_EXECUTABLE',
    ],
    environment: {'NAUTERM_RESTART_EXECUTABLE': executable},
    mode: io.ProcessStartMode.detached,
  );
}

Future<void> quitFromStartupErrorDialog({
  required bool hasDataDirectoryLock,
}) async {
  if (io.Platform.isMacOS) {
    try {
      await _appMenuChannel.invokeMethod<void>('terminateApplication');
      return;
    } on MissingPluginException {
      // Older macOS runners can still perform shutdown through the root.
    }
  }
  if (!hasDataDirectoryLock) io.exit(0);
  if (await (_rootController?.requestQuit() ?? Future.value(true))) {
    await quitNautermApplication();
    io.exit(0);
  }
}

Future<bool> restartNautermApplication({
  bool launchInstalledExecutable = true,
}) async {
  final shouldQuit =
      await (_rootController?.requestQuit() ?? Future.value(true));
  if (!shouldQuit) {
    return false;
  }
  if (launchInstalledExecutable) {
    if (io.Platform.isLinux) {
      await launchUnixExecutableAfterQuit(io.Platform.resolvedExecutable);
    } else {
      await io.Process.start(
        io.Platform.resolvedExecutable,
        const [],
        mode: io.ProcessStartMode.detached,
      );
    }
  }
  await quitNautermApplication();
  return true;
}

void forgetMainWindow() {
  _windowGeometryPersistTimer?.cancel();
  _windowGeometryPersistTimer = null;
  _mainWindowId = null;
  _mainWindowMaximized = false;
  fullscreenNotifier.value = false;
}

void closeSettingsWindow() {
  _rootController?.closeSettingsWindow();
}

void markSettingsWindowRequested(bool requested) {
  _settingsWindowRequested = requested;
}

void hideMainWindowTitleBar() {
  final id = _mainWindowId;
  if (id != null) {
    final window = WindowManager.instance.get(id);
    if (window != null) {
      _applyMainWindowChrome(window);
    }
  } else {
    withMainWindow((window) {
      _mainWindowId = window.id;
      _applyMainWindowChrome(window);
    });
  }
}

void _applyMainWindowChrome(Window window) {
  if (defaultTargetPlatform == TargetPlatform.linux) {
    window.backgroundColor = const Color(0x00000000).toNative();
  }
  if (_usesNativeWindowControls()) {
    window.setContentUnderTitleBar(true);
  } else if (defaultTargetPlatform != TargetPlatform.linux) {
    window.titleBarStyle = TitleBarStyle.hidden;
  }
  window.isWindowControlButtonsVisible = _usesNativeWindowControls();
  _centerTrafficLights(window);
}

void updateMainWindowTitleBarInteractiveRegion(Object key, Rect region) {
  if (defaultTargetPlatform != TargetPlatform.macOS) {
    return;
  }
  if (_mainWindowTitleBarInteractiveRegions[key] == region) {
    return;
  }
  _mainWindowTitleBarInteractiveRegions[key] = region;
  _scheduleMainWindowTitleBarRegionsUpdate();
}

void removeMainWindowTitleBarInteractiveRegion(Object key) {
  if (defaultTargetPlatform != TargetPlatform.macOS ||
      _mainWindowTitleBarInteractiveRegions.remove(key) == null) {
    return;
  }
  _scheduleMainWindowTitleBarRegionsUpdate();
}

void _scheduleMainWindowTitleBarRegionsUpdate() {
  if (_mainWindowTitleBarRegionsUpdateScheduled) {
    return;
  }
  _mainWindowTitleBarRegionsUpdateScheduled = true;
  scheduleMicrotask(() async {
    _mainWindowTitleBarRegionsUpdateScheduled = false;
    final regions = _mainWindowTitleBarInteractiveRegions.values
        .map(
          (region) => <String, double>{
            'x': region.left,
            'y': region.top,
            'width': region.width,
            'height': region.height,
          },
        )
        .toList(growable: false);
    try {
      await _titleBarRegionsChannel.invokeMethod<void>(
        'setInteractiveRegions',
        regions,
      );
    } on MissingPluginException {
      // Widget tests and non-macOS embedders do not install the native bridge.
    }
  });
}

void _centerTrafficLights(Window window) {
  if (defaultTargetPlatform != TargetPlatform.macOS) return;
  // Tauri uses: titleBarHeight = buttonHeight + y
  // Top bar is 44px, buttons are ~12px, so y = 44 - 12 = 32
  // x is the left offset (default macOS is 8).
  unawaited(
    _titleBarRegionsChannel.invokeMethod<void>('positionWindowControls'),
  );
}

void startMainWindowDrag() {
  withMainWindow((window) => window.startDragging());
}

final ValueNotifier<bool> fullscreenNotifier = ValueNotifier<bool>(false);

bool isMainWindowFullscreen() => fullscreenNotifier.value;

Size resizeMainWindow(Size requestedSize) {
  final window = _mainWindow();
  final display =
      _displayForWindow(window) ?? DisplayManager.instance.getPrimary();
  final size = _clampMainWindowSize(requestedSize, display?.workArea.toRect());
  terminalWindowWidth = size.width;
  terminalWindowHeight = size.height;
  if (window != null) {
    if (window.isMaximized) {
      window.unmaximize();
      _mainWindowMaximized = false;
    }
    window.setSize(size.toNative(), false);
  }
  _scheduleMainWindowGeometryPersist();
  return size;
}

void captureMainWindowGeometry() {
  final window = _mainWindow();
  if (window == null || !_isNormalWindow(window)) {
    return;
  }
  _applyMainWindowBounds(window.bounds.toRect());
  _scheduleMainWindowGeometryPersist();
}

Future<void> persistMainWindowGeometry() async {
  if (_dataDirectoryUnavailable) return;
  _windowGeometryPersistTimer?.cancel();
  _windowGeometryPersistTimer = null;
  try {
    await NautermConfigStore(NautermPaths.resolve())
        .saveRuntimeSettings(currentNautermRuntimeSettings());
  } on Object {
    // Geometry persistence must never disrupt window interaction or shutdown.
  }
}

void withMainWindow(void Function(Window window) action) {
  final mainWindow = _mainWindow();
  if (mainWindow != null) {
    action(mainWindow);
  }
}

Window? _mainWindow() {
  final id = _mainWindowId;
  if (id != null) {
    final window = WindowManager.instance.get(id);
    if (window != null) {
      return window;
    }
  }

  for (final window in _allWindows()) {
    if (window.title == mainWindowTitle) {
      _mainWindowId = window.id;
      return window;
    }
  }

  return null;
}

List<Window> _allWindows() {
  try {
    return WindowManager.instance.getAll();
  } on Object {
    return const [];
  }
}

void _restoreMainWindowGeometry(Window window, Display primaryDisplay) {
  final savedSize = Size(
    terminalWindowWidth ?? mainWindowSize.width,
    terminalWindowHeight ?? mainWindowSize.height,
  );
  final savedPosition = terminalWindowX != null && terminalWindowY != null
      ? Offset(terminalWindowX!, terminalWindowY!)
      : null;
  final targetDisplay = savedPosition == null
      ? primaryDisplay
      : _displayForSavedGeometry(savedPosition, savedSize) ?? primaryDisplay;
  final size = _clampMainWindowSize(savedSize, targetDisplay.workArea.toRect());

  window.setSize(size.toNative(), false);
  if (savedPosition != null &&
      _windowPositionIsVisible(
        savedPosition,
        size,
        targetDisplay.workArea.toRect(),
      )) {
    window.position = savedPosition.toNative();
  } else {
    _centerWindow(window, targetDisplay, size);
  }
}

Display? _displayForSavedGeometry(Offset position, Size size) {
  final bounds = position & size;
  for (final display in _allDisplays()) {
    final visible = bounds.intersect(display.workArea.toRect());
    if (visible.width >= 64 && visible.height >= 48) {
      return display;
    }
  }
  return null;
}

Display? _displayForWindow(Window? window) {
  if (window == null) {
    return null;
  }
  final bounds = window.bounds.toRect();
  Display? best;
  var bestArea = 0.0;
  for (final display in _allDisplays()) {
    final visible = bounds.intersect(display.workArea.toRect());
    final area = math.max(0.0, visible.width) * math.max(0.0, visible.height);
    if (area > bestArea) {
      bestArea = area;
      best = display;
    }
  }
  return best;
}

List<Display> _allDisplays() {
  try {
    return DisplayManager.instance.getAll();
  } on Object {
    return const [];
  }
}

Size _clampMainWindowSize(Size size, Rect? workArea) {
  return _clampWindowSize(size, mainWindowMinSize, workArea);
}

Size _clampWindowSize(Size size, Size minSize, Rect? workArea) {
  final maximumWidth = math.max(minSize.width, workArea?.width ?? size.width);
  final maximumHeight = math.max(
    minSize.height,
    workArea?.height ?? size.height,
  );
  final width =
      (_isValidWindowDimension(size.width) ? size.width : mainWindowSize.width)
          .clamp(minSize.width, maximumWidth)
          .toDouble();
  final height =
      (_isValidWindowDimension(size.height)
              ? size.height
              : mainWindowSize.height)
          .clamp(minSize.height, maximumHeight)
          .toDouble();
  return Size(width, height);
}

bool _windowPositionIsVisible(Offset position, Size size, Rect workArea) {
  final visible = (position & size).intersect(workArea);
  return visible.width >= 64 && visible.height >= 48;
}

bool _isNormalWindow(Window window) {
  return !_mainWindowMaximized &&
      !window.isMaximized &&
      !window.isMinimized &&
      !window.isFullScreen;
}

void _applyMainWindowBounds(Rect bounds) {
  if (_isValidWindowDimension(bounds.width) &&
      _isValidWindowDimension(bounds.height)) {
    terminalWindowWidth = bounds.width;
    terminalWindowHeight = bounds.height;
  }
  if (bounds.left.isFinite && bounds.top.isFinite) {
    terminalWindowX = bounds.left;
    terminalWindowY = bounds.top;
  }
}

bool _isValidWindowDimension(double value) => value.isFinite && value > 0;

void _scheduleMainWindowGeometryPersist() {
  if (_dataDirectoryUnavailable) return;
  _windowGeometryPersistTimer?.cancel();
  _windowGeometryPersistTimer = Timer(
    const Duration(milliseconds: 400),
    () => unawaited(persistMainWindowGeometry()),
  );
}

void _positionWindow(
  Window window,
  Display display, {
  required Size size,
  required Size minSize,
}) {
  final workArea = display.workArea.toRect();
  final clampedSize = _clampWindowSize(size, minSize, workArea);

  window.setSize(clampedSize.toNative(), false);
  _centerWindow(window, display, clampedSize);
}

void _centerWindow(Window window, Display display, Size size) {
  final workArea = display.workArea.toRect();
  final startX = workArea.left + (workArea.width - size.width) / 2;
  final startY = workArea.top + (workArea.height - size.height) / 2;
  window.position = Offset(startX, startY).toNative();
}

bool _usesNativeWindowControls() {
  return defaultTargetPlatform == TargetPlatform.macOS;
}
