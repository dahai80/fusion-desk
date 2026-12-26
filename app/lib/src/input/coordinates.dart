import 'dart:math' as math;
import 'dart:ui';

/// Normalized remote point in 0..1 video coordinates.
final class RemotePoint {
    const RemotePoint(this.x, this.y);

    final double x;
    final double y;
}

/// Displayed video rectangle in view (logical pixel) coordinates.
final class VideoRect {
    const VideoRect({
        required this.left,
        required this.top,
        required this.width,
        required this.height,
    });

    final double left;
    final double top;
    final double width;
    final double height;

    Offset get center {
        return Offset(left + width / 2, top + height / 2);
    }

    bool contains(Offset point) {
        return point.dx >= left &&
            point.dx <= left + width &&
            point.dy >= top &&
            point.dy <= top + height;
    }
}

/// Maps fitted/zoomed/panned viewport positions to normalized protocol
/// coordinates. All inputs are Flutter logical pixels, so the mapping is
/// device-pixel-ratio independent by construction. Positions outside the
/// video never map, and clicks outside the video must be dropped.
final class ViewportMapper {
    // Body assignment, not an initializing formal: the public parameter
    // names must not leak the private field names.
    ViewportMapper({required double videoWidth, required double videoHeight}) {
        _videoWidth = videoWidth;
        _videoHeight = videoHeight;
    }

    late double _videoWidth;
    late double _videoHeight;
    double _insetLeft = 0;
    double _insetTop = 0;
    double _usableWidth = 0;
    double _usableHeight = 0;
    double _zoom = 1;
    double _panX = 0;
    double _panY = 0;
    RemotePoint _focus = const RemotePoint(0.5, 0.5);
    VideoRect _rect = const VideoRect(left: 0, top: 0, width: 0, height: 0);

    VideoRect get videoRect => _rect;
    Size get videoSize => Size(_videoWidth, _videoHeight);

    bool updateVideoSize(double width, double height) {
        if (width <= 0 || height <= 0 || (width == _videoWidth && height == _videoHeight)) {
            return false;
        }
        _videoWidth = width;
        _videoHeight = height;
        _relayout();
        return true;
    }

    void layout({
        required double viewWidth,
        required double viewHeight,
        double zoom = 1,
        RemotePoint focus = const RemotePoint(0.5, 0.5),
        double panX = 0,
        double panY = 0,
        double insetLeft = 0,
        double insetTop = 0,
        double insetRight = 0,
        double insetBottom = 0,
    }) {
        _insetLeft = insetLeft;
        _insetTop = insetTop;
        _usableWidth = (viewWidth - insetLeft - insetRight).clamp(0.0, viewWidth);
        _usableHeight = (viewHeight - insetTop - insetBottom).clamp(0.0, viewHeight);
        _zoom = zoom;
        _focus = focus;
        _panX = panX;
        _panY = panY;
        _relayout();
    }

    /// Normalized point for a local position, or null when outside the video.
    RemotePoint? toRemote(Offset local) {
        if (_rect.width <= 0 || _rect.height <= 0) {
            return null;
        }
        if (!_rect.contains(local)) {
            return null;
        }
        return RemotePoint(
            _clamp01((local.dx - _rect.left) / _rect.width),
            _clamp01((local.dy - _rect.top) / _rect.height),
        );
    }

    /// Normalized point clamped into the video: drags that leave the frame
    /// park at the edge instead of escaping 0..1.
    RemotePoint toRemoteClamped(Offset local) {
        if (_rect.width <= 0 || _rect.height <= 0) {
            return const RemotePoint(0, 0);
        }
        final x = (local.dx - _rect.left) / _rect.width;
        final y = (local.dy - _rect.top) / _rect.height;
        return RemotePoint(_clamp01(x), _clamp01(y));
    }

    Offset toLocal(RemotePoint remote) {
        return Offset(
            _rect.left + remote.x * _rect.width,
            _rect.top + remote.y * _rect.height,
        );
    }

    void _relayout() {
        if (_usableWidth <= 0 || _usableHeight <= 0 || _videoWidth <= 0 || _videoHeight <= 0) {
            _rect = const VideoRect(left: 0, top: 0, width: 0, height: 0);
            return;
        }
        final baseScale = math.min(_usableWidth / _videoWidth, _usableHeight / _videoHeight);
        final scale = baseScale * math.max(1.0, _zoom);
        final width = _videoWidth * scale;
        final height = _videoHeight * scale;
        final centerX = _usableWidth / 2 - width * _focus.x - _panX;
        final centerY = _usableHeight / 2 - height * _focus.y - _panY;
        final left = width <= _usableWidth
            ? (_usableWidth - width) / 2
            : centerX.clamp(_usableWidth - width, 0.0);
        final top = height <= _usableHeight
            ? (_usableHeight - height) / 2
            : centerY.clamp(_usableHeight - height, 0.0);
        _rect = VideoRect(
            left: _insetLeft + left,
            top: _insetTop + top,
            width: width,
            height: height,
        );
    }

    static double _clamp01(double value) {
        return value.clamp(0.0, 1.0);
    }
}
