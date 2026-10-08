import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../helpers/tablet_daw_panel_layout.dart';
import 'editor_toolbar_ui.dart';
import 'editor_window_drag_exclusion.dart';

/// Slim macOS window chrome, separate from the editor's actionable toolbar.
/// AppKit still draws and operates the real horizontal window buttons.
class EditorMacTitleBar extends StatelessWidget {
  const EditorMacTitleBar({
    super.key,
    required this.enabled,
    required this.projectName,
    required this.child,
  });

  static const height = 36.0;
  final bool enabled;
  final String projectName;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final name = projectName.trim().isEmpty ? 'Untitled Project' : projectName;
    final title = 'Mixroom | $name';
    return Column(
      children: [
        SizedBox(
          key: const ValueKey('editor_mac_title_bar'),
          height: height,
          child: ColoredBox(
            color: Colors.black,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const Positioned(
                  left: 0,
                  top: 0,
                  child: EditorMacWindowControls(
                    centerFromTop: height / 2,
                    height: height,
                  ),
                ),
                Center(
                  // Symmetric insets keep the title centered in the window,
                  // while long names never overlap the native controls.
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 88),
                    child: Text(
                      title,
                      key: const ValueKey('editor_mac_window_title'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: 'Pretendard',
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: Color.fromRGBO(244, 244, 244, .70),
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

/// Figma's circular Back control, retaining the editor's navigation callback.
class EditorBackButton extends StatelessWidget {
  const EditorBackButton({
    super.key,
    required this.onTap,
    required this.label,
    this.visualSize = size,
    this.hitSize = size,
  });

  final VoidCallback onTap;
  final String label;
  final double visualSize;
  final double hitSize;
  static const double size = 48;
  static const String iconAsset = 'assets/daw/editor_back.svg';

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return EditorWindowDragExclusion(
      child: Semantics(
        identifier: 'daw.navigation.back',
        child: TooltipVisibility(
          visible: false,
          child: Semantics(
            tooltip: label,
            child: Tooltip(
              message: label,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onTap,
                child: SizedBox.square(
                  dimension: hitSize,
                  child: Center(
                    child: GlassButton.custom(
                      label: label,
                      onTap: onTap,
                      width: visualSize,
                      height: visualSize,
                      quality: GlassQuality.standard,
                      shape: const LiquidOval(),
                      settings: const LiquidGlassSettings(
                        glassColor: EditorToolbarStyle.mainGlassColor,
                      ),
                      interactionScale: reduceMotion ? 1 : null,
                      stretch: reduceMotion
                          ? 0
                          : EditorToolbarStyle.pressStretch,
                      child: Center(
                        child: Transform.translate(
                          offset: EditorToolbarStyle.backOpticalOffset,
                          child: SvgPicture.asset(
                            iconAsset,
                            width: 10,
                            height: 18,
                            // Preserve the SVG's 10×18 geometry inside a smaller desktop slot.
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The native controls share the left rail's width rather than adding width to
/// it. In fullscreen their slot collapses and the project header uses the space.
class EditorLeadingHeader extends StatelessWidget {
  const EditorLeadingHeader({
    super.key,
    required this.width,
    required this.centerFromTop,
    required this.headerBuilder,
    this.showNativeControls = false,
    this.height = EditorBackButton.size,
    this.verticalNativeControls = false,
  });

  final double width;
  final double centerFromTop;
  final bool showNativeControls;
  final double height;
  final bool verticalNativeControls;
  final Widget Function(double width) headerBuilder;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: Row(
      children: [
        if (showNativeControls)
          EditorMacWindowControls(
            centerFromTop: centerFromTop,
            height: height,
            vertical: verticalNativeControls,
          ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) =>
                headerBuilder(constraints.maxWidth),
          ),
        ),
      ],
    ),
  );
}

/// Reserves a macOS-only slot; AppKit draws and operates the real window buttons.
/// Mounted only in the editor, so leaving it restores the original window chrome.
class EditorMacWindowControls extends StatefulWidget {
  const EditorMacWindowControls({
    super.key,
    required this.centerFromTop,
    this.height = EditorBackButton.size,
    this.vertical = false,
  });

  static const double reservedWidth = 72;
  static const double verticalReservedWidth =
      EditorToolbarStyle.macNativeControlSlotWidth;
  final double centerFromTop;
  final double height;
  final bool vertical;

  @override
  State<EditorMacWindowControls> createState() =>
      _EditorMacWindowControlsState();
}

class _EditorMacWindowControlsState extends State<EditorMacWindowControls> {
  static const _channel = MethodChannel('mixroom/editor_window_controls');
  static _EditorMacWindowControlsState? _activeOwner;
  bool _fullscreen = false;
  int _fullscreenRevision = 0;
  Animation<double>? _routeAnimation;
  ModalRoute<dynamic>? _route;
  bool _leavingRoute = false;
  bool _reduceMotion = false;
  bool _nativeLayoutApplied = false;

  void _handleRouteStatus(AnimationStatus status) {
    if (!identical(_activeOwner, this)) return;
    final leaving =
        status == AnimationStatus.reverse ||
        (status == AnimationStatus.dismissed && _route?.isCurrent == false);
    if (_leavingRoute == leaving) return;
    _leavingRoute = leaving;
    // Page routes retain their widgets until the reverse animation completes.
    // Restore AppKit chrome at navigation start, not delayed widget disposal.
    // A cancelled back gesture resumes the editor's original native layout.
    _position(leaving ? null : widget.centerFromTop);
  }

  void _updateFullscreen(bool fullscreen) {
    if (mounted && _fullscreen != fullscreen) {
      setState(() => _fullscreen = fullscreen);
    }
  }

  Future<void> _handleWindowEvent(MethodCall call) async {
    if (call.method == 'fullscreenChanged' && call.arguments is bool) {
      _fullscreenRevision++;
      _updateFullscreen(call.arguments as bool);
    }
  }

  Future<void> _position(double? centerFromTop) async {
    _nativeLayoutApplied = centerFromTop != null;
    final revision = _fullscreenRevision;
    try {
      final fullscreen = await _channel.invokeMethod<bool>('position', {
        'centerFromTop': centerFromTop,
        'leftInset': widget.vertical
            ? TabletDawPanelLayout.macOSTrafficLightLeftInset
            : 12.0,
        'vertical': widget.vertical,
        'reduceMotion': _reduceMotion,
      });
      // Also handles opening the editor in an already-fullscreen window. A
      // newer native transition must take precedence over an earlier reply.
      if (centerFromTop != null &&
          identical(_activeOwner, this) &&
          !_leavingRoute &&
          revision == _fullscreenRevision &&
          fullscreen != null) {
        _updateFullscreen(fullscreen);
      }
    } on MissingPluginException {
      // Widget tests and non-native preview hosts have no AppKit window.
    } on PlatformException catch (error) {
      debugPrint('Editor window controls: ${error.message}');
    }
  }

  @override
  void initState() {
    super.initState();
    _activeOwner = this;
    _channel.setMethodCallHandler(_handleWindowEvent);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    _route = ModalRoute.of(context);
    final animation = _route?.animation;
    if (!identical(_routeAnimation, animation)) {
      _routeAnimation?.removeStatusListener(_handleRouteStatus);
      _routeAnimation = animation;
      animation?.addStatusListener(_handleRouteStatus);
    }
    _leavingRoute =
        animation?.status == AnimationStatus.reverse ||
        (animation?.status == AnimationStatus.dismissed &&
            _route?.isCurrent == false);
    if (identical(_activeOwner, this)) {
      _position(_leavingRoute ? null : widget.centerFromTop);
    }
  }

  @override
  void didUpdateWidget(EditorMacWindowControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.centerFromTop != widget.centerFromTop ||
        oldWidget.vertical != widget.vertical) {
      if (identical(_activeOwner, this)) {
        _position(_leavingRoute ? null : widget.centerFromTop);
      }
    }
  }

  @override
  void reassemble() {
    super.reassemble();
    if (identical(_activeOwner, this)) {
      _position(_leavingRoute ? null : widget.centerFromTop);
    }
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_handleRouteStatus);
    // A responsive header can mount its replacement before disposing the old
    // slot. The old slot must not reset the new owner's native layout/handler.
    if (identical(_activeOwner, this)) {
      _activeOwner = null;
      _channel.setMethodCallHandler(null);
      if (_nativeLayoutApplied) _position(null);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: _fullscreen
        ? 0
        : widget.vertical
        ? EditorMacWindowControls.verticalReservedWidth
        : EditorMacWindowControls.reservedWidth,
    height: widget.height,
  );
}
