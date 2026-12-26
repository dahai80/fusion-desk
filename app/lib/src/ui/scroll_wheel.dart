import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'localization.dart';

/// Scrolls at the host cursor. The rest of the video remains interactive.
class ScrollWheelPanel extends StatefulWidget {
  const ScrollWheelPanel({super.key, required this.strings, required this.onScroll});

  static const double width = 44;
  static const double height = 144;

  final UiStrings strings;
  final ValueChanged<double> onScroll;

  @override
  State<ScrollWheelPanel> createState() => _ScrollWheelPanelState();
}

class _ScrollWheelPanelState extends State<ScrollWheelPanel> {
  double _offset = 0;
  Offset _moveStart = Offset.zero;
  Offset? _position;
  Size? _positionSize;

  void _drag(DragUpdateDetails event) {
    final delta = event.delta.dy;
    if (delta == 0) return;
    setState(() => _offset = (_offset + delta) % 9);
    widget.onScroll(delta * 2.4);
  }

  Widget _step(bool up) {
    return Semantics(
      button: true,
      label: up ? widget.strings.wheelUp : widget.strings.wheelDown,
      child: InkWell(
        key: Key(up ? 'wheel.up' : 'wheel.down'),
        onTap: () => widget.onScroll(up ? 144 : -144),
        child: Center(child: Icon(
          up ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
          color: Colors.white, size: 26,
        )),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final width = size.width.clamp(0.0, ScrollWheelPanel.width);
      final height = size.height.clamp(0.0, ScrollWheelPanel.height);
      final limit = Offset(size.width - width, size.height - height);
      // A changed viewport (keyboard, rotation) gets the safe default again.
      final position = _positionSize == size ? _position ?? limit : limit;
      return Stack(children: [
        Positioned(
          left: position.dx,
          top: position.dy,
          width: width,
          height: height,
          child: GestureDetector(
            onLongPressStart: (_) {
              _moveStart = position;
              HapticFeedback.selectionClick();
            },
            onLongPressMoveUpdate: (event) {
              final next = _moveStart + event.offsetFromOrigin;
              setState(() {
                _positionSize = size;
                _position = Offset(
                  next.dx.clamp(0.0, limit.dx),
                  next.dy.clamp(0.0, limit.dy),
                );
              });
            },
            child: Opacity(
              key: const Key('wheel.opacity'),
              opacity: 0.5,
              child: _wheel(),
            ),
          ),
        ),
      ]);
    });
  }

  Widget _wheel() {
    return Material(
      key: const Key('wheel.panel'),
      elevation: 0,
      color: const Color(0xff1b2029),
      shape: const StadiumBorder(side: BorderSide(color: Colors.white30)),
      clipBehavior: Clip.antiAlias,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: _drag,
        child: SizedBox(
          width: ScrollWheelPanel.width,
          height: ScrollWheelPanel.height,
          child: LayoutBuilder(builder: (context, constraints) {
            final arrows = constraints.maxHeight >= 112;
            final button = (constraints.maxHeight / 3).clamp(0.0, 42.0);
            return Column(children: [
              if (arrows) SizedBox(height: button, child: _step(true)),
              Expanded(
                child: Semantics(
                  container: true,
                  label: widget.strings.wheelDrag,
                  onIncrease: () => widget.onScroll(144),
                  onDecrease: () => widget.onScroll(-144),
                  child: CustomPaint(
                    painter: _Ridges(_offset),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              if (arrows) SizedBox(height: button, child: _step(false)),
            ]);
          }),
        ),
      ),
    );
  }
}

class _Ridges extends CustomPainter {
  const _Ridges(this.offset);
  final double offset;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 2..strokeCap = StrokeCap.round;
    for (var y = offset; y < size.height; y += 9) {
      final depth = 1 - (2 * y / size.height - 1).abs();
      final radius = 6 + 7 * depth;
      paint.color = Color.lerp(Colors.white10, const Color(0xffa5dbff), depth)!;
      canvas.drawLine(Offset(size.width / 2 - radius, y), Offset(size.width / 2 + radius, y), paint);
    }
  }

  @override
  bool shouldRepaint(_Ridges oldDelegate) => oldDelegate.offset != offset;
}
