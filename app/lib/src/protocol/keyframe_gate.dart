final class KeyframeGate {
  static const Duration interval = Duration(milliseconds: 500);

  final Map<int, DateTime> _lastRequested = <int, DateTime>{};

  bool allow(int stream, DateTime now) {
    final last = _lastRequested[stream];
    if (last != null && now.difference(last) < interval) {
      return false;
    }
    _lastRequested[stream] = now;
    return true;
  }

  void reset() {
    _lastRequested.clear();
  }
}
