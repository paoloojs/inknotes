// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 InkNotes Contributors
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Horizontal scrollable middle toolbar strip with:
/// - centered alignment when content fits without scrolling,
/// - touch/mouse drag + mouse-wheel vertical-to-horizontal scroll conversion,
/// - subtle left/right edge fades rendered only when scrollable in that direction.
class ScrollableToolbarCenter extends StatefulWidget {
  const ScrollableToolbarCenter({
    super.key,
    required this.fadeColor,
    required this.child,
  });

  final Color fadeColor;
  final Widget child;

  @override
  State<ScrollableToolbarCenter> createState() =>
      _ScrollableToolbarCenterState();
}

class _ScrollableToolbarCenterState extends State<ScrollableToolbarCenter> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<({bool left, bool right})> _edgeFades =
      ValueNotifier<({bool left, bool right})>((left: false, right: false));

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_syncEdgeFades);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
  }

  @override
  void didUpdateWidget(covariant ScrollableToolbarCenter oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
  }

  @override
  void dispose() {
    _scrollController.removeListener(_syncEdgeFades);
    _scrollController.dispose();
    _edgeFades.dispose();
    super.dispose();
  }

  void _syncEdgeFades() {
    if (!mounted || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final canLeft = pos.pixels > 1.0;
    final canRight = pos.pixels < pos.maxScrollExtent - 1.0;
    final prev = _edgeFades.value;
    if (prev.left != canLeft || prev.right != canRight) {
      _edgeFades.value = (left: canLeft, right: canRight);
    }
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_scrollController.hasClients) return;
    if (event.scrollDelta.dy == 0.0) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions || pos.maxScrollExtent <= 0.0) return;

    GestureBinding.instance.pointerSignalResolver.register(event, (
      PointerSignalEvent resolved,
    ) {
      if (resolved is! PointerScrollEvent || !_scrollController.hasClients) {
        return;
      }
      final current = _scrollController.position;
      if (!current.hasContentDimensions || current.maxScrollExtent <= 0.0) {
        return;
      }
      final target = (current.pixels + resolved.scrollDelta.dy).clamp(
        0.0,
        current.maxScrollExtent,
      );
      if (target != current.pixels) {
        _scrollController.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerSignal: _handlePointerSignal,
      child: LayoutBuilder(
        builder: (context, constraints) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _syncEdgeFades());
          return Stack(
            alignment: Alignment.center,
            children: [
              ScrollConfiguration(
                behavior: const _ToolbarHorizontalScrollBehavior(),
                child: SingleChildScrollView(
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  physics: const ClampingScrollPhysics(),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: Center(child: widget.child),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: ValueListenableBuilder<({bool left, bool right})>(
                    valueListenable: _edgeFades,
                    builder: (context, fades, _) {
                      if (!fades.left && !fades.right) {
                        return const SizedBox.shrink();
                      }
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          if (fades.left)
                            Container(
                              width: 22,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    widget.fadeColor,
                                    widget.fadeColor.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                          if (fades.right)
                            Container(
                              width: 22,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    widget.fadeColor.withValues(alpha: 0.0),
                                    widget.fadeColor,
                                  ],
                                ),
                              ),
                            )
                          else
                            const SizedBox.shrink(),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ToolbarHorizontalScrollBehavior extends MaterialScrollBehavior {
  const _ToolbarHorizontalScrollBehavior();

  @override
  Set<PointerDeviceKind> get dragDevices => const <PointerDeviceKind>{
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}
